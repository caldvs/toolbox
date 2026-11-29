import AppKit
import AVFoundation

@MainActor
final class DictationState: ObservableObject {
    enum ModelStatus: Equatable {
        case idle, downloading(Double), loading, ready, failed(String)
    }
    enum Phase: Equatable { case idle, listening, transcribing, notice(String) }

    @Published var modelStatus: ModelStatus = .idle
    @Published var phase: Phase = .idle
    @Published var level: Float = 0
    /// Recent voice levels, oldest first, for the scrolling waveform.
    @Published var levelHistory: [Float] = Array(repeating: 0, count: DictationState.historyLength)
    static let historyLength = 36
    @Published var history: [Dictation] = []
    @Published var replacements: [Replacement] = []
    /// Dictations that had nowhere to go (no text field had focus), newest first. Shown in the notch
    /// until you copy or dismiss them. Saved in unplaced.json.
    @Published var unplaced: [Dictation] = []
    /// How many unplaced dictations to keep, 1–10.
    @Published var unplacedLimit: Int {
        didSet {
            let clamped = min(10, max(1, unplacedLimit))
            if clamped != unplacedLimit { unplacedLimit = clamped; return }
            UserDefaults.standard.set(unplacedLimit, forKey: "unplacedLimit")
            trimUnplaced()
        }
    }
    @Published var micGranted = false
    @Published var axGranted = false
    @Published var globeKeyFree = true

    @Published var model: SpeechModel {
        didSet { UserDefaults.standard.set(model.rawValue, forKey: "model"); loadModel() }
    }
    @Published var removeFillers: Bool { didSet { UserDefaults.standard.set(removeFillers, forKey: "removeFillers") } }
    @Published var nearVoice: NearVoiceGate.Strength {
        didSet { UserDefaults.standard.set(nearVoice.rawValue, forKey: "nearVoice") }
    }
    /// The user's learned voice level (dBFS), which the near-voice threshold is set relative to.
    private var voiceLevel: Float {
        get { UserDefaults.standard.object(forKey: "voiceLevel") as? Float ?? NearVoiceGate.defaultVoiceLevel }
        set { UserDefaults.standard.set(newValue, forKey: "voiceLevel") }
    }
    @Published var voiceIsolation: Bool {
        didSet { UserDefaults.standard.set(voiceIsolation, forKey: "voiceIsolation"); recorder.voiceProcessing = voiceIsolation }
    }
    @Published var chime: ChimeStyle { didSet { UserDefaults.standard.set(chime.rawValue, forKey: "chime") } }
    @Published var restoreClipboard: Bool { didSet { UserDefaults.standard.set(restoreClipboard, forKey: "restoreClipboard") } }

    let transcriber = Transcriber()
    private let chimes = ChimePlayer()
    private let recorder = AudioRecorder()
    private let fnMonitor = FnKeyMonitor()
    private var targetApp: String?
    private var noticeTask: Task<Void, Never>?
    /// While a dictation with nowhere to go waits for a text field (`waitForTextField`).
    private var waitTask: Task<Void, Never>?
    private var escMonitor: Any?
    static let waitForFieldSeconds: Double = 30
    private var permissionTimer: Timer?

    init() {
        Self.importMurmurSettingsOnce()
        let d = UserDefaults.standard
        d.register(defaults: ["model": SpeechModel.parakeetV2.rawValue, "removeFillers": true,
                              "restoreClipboard": true])
        model = SpeechModel(rawValue: d.string(forKey: "model") ?? "") ?? .parakeetV2
        removeFillers = d.bool(forKey: "removeFillers")
        nearVoice = NearVoiceGate.Strength(rawValue: d.string(forKey: "nearVoice") ?? "") ?? .medium
        voiceIsolation = d.bool(forKey: "voiceIsolation")
        // Older builds stored an on/off "playSounds" flag.
        let legacyOff = d.object(forKey: "playSounds") as? Bool == false
        chime = ChimeStyle(rawValue: d.string(forKey: "chime") ?? "") ?? (legacyOff ? .off : .tap)
        restoreClipboard = d.bool(forKey: "restoreClipboard")
        let limit = d.object(forKey: "unplacedLimit") as? Int ?? 5
        unplacedLimit = min(10, max(1, limit))
        unplaced = MurmurStore.load("unplaced.json", as: [Dictation].self) ?? []
        history = MurmurStore.load("history.json", as: [Dictation].self) ?? []
        replacements = MurmurStore.load("dictionary.json", as: [Replacement].self) ?? []

        recorder.voiceProcessing = voiceIsolation
        recorder.onLevel = { [weak self] lvl in
            Task { @MainActor in
                guard let self, self.phase == .listening else { return }
                // Fast attack, slower release reads more naturally.
                self.level = lvl > self.level ? lvl : self.level * 0.75 + lvl * 0.25
                self.levelHistory.removeFirst()
                self.levelHistory.append(self.level)
            }
        }
        fnMonitor.onPress = { [weak self] in Task { @MainActor in self?.beginDictation() } }
        fnMonitor.onRelease = { [weak self] in Task { @MainActor in self?.endDictation() } }
        fnMonitor.onCancel = { [weak self] in Task { @MainActor in self?.cancelDictation() } }
    }

    /// True while the feature is switched on: fn is watched and the model is loaded.
    private(set) var running = false

    func start() {
        guard !running else { return }
        running = true
        refreshPermissions()
        fnMonitor.start()
        if modelStatus != .ready { loadModel() }
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshPermissions() }
        }
    }

    /// Stops watching fn (and drops any dictation in progress). The model stays loaded so turning it back on is instant.
    func stop() {
        guard running else { return }
        running = false
        cancelDictation()
        stopWaiting()
        fnMonitor.stop()
        permissionTimer?.invalidate()
        permissionTimer = nil
    }

    /// The standalone Murmur app kept its settings under `dev.callum.murmur`; copy them across once
    /// so dictation behaves the same here. Its history and dictionary are shared files, so they need no copying.
    private static func importMurmurSettingsOnce() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: "murmurSettingsImported") else { return }
        d.set(true, forKey: "murmurSettingsImported")
        guard let old = UserDefaults(suiteName: "dev.callum.murmur") else { return }
        for key in ["model", "removeFillers", "nearVoice", "voiceLevel", "voiceIsolation", "chime", "playSounds",
                    "restoreClipboard"] {
            if let value = old.object(forKey: key), d.object(forKey: key) == nil { d.set(value, forKey: key) }
        }
    }

    // MARK: Model

    func loadModel() {
        let model = self.model
        modelStatus = .downloading(0)
        Task.detached(priority: .utility) { Transcriber.removeAbandonedCompiles() }
        Task {
            do {
                try await transcriber.load(model) { p in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.modelStatus = p >= 0.999 ? .loading : .downloading(p)
                    }
                }
                modelStatus = .ready
            } catch {
                modelStatus = .failed(error.localizedDescription)
            }
        }
    }

    // MARK: Permissions

    func refreshPermissions() {
        micGranted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        let ax = TextInserter.accessibilityGranted
        if ax && !axGranted && running { fnMonitor.start() } // monitors only see global events once trusted
        axGranted = ax
        let fnUsage = CFPreferencesCopyAppValue("AppleFnUsageType" as CFString, "com.apple.HIToolbox" as CFString) as? Int
        globeKeyFree = (fnUsage ?? 1) == 0
    }

    func requestMicrophone() {
        AVCaptureDevice.requestAccess(for: .audio) { _ in
            Task { @MainActor in self.refreshPermissions() }
        }
        if AVCaptureDevice.authorizationStatus(for: .audio) == .denied {
            open("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
        }
    }

    func requestAccessibility() {
        TextInserter.requestAccessibility()
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    /// macOS's mic-mode picker (Standard / Voice Isolation / Wide Spectrum). Voice Isolation only applies
    /// while Murmur is using voice processing, i.e. with the Voice isolation setting on.
    func showMicModes() { AVCaptureDevice.showSystemUserInterface(.microphoneModes) }

    var micModeName: String {
        switch AVCaptureDevice.activeMicrophoneMode {
        case .voiceIsolation: return "Voice Isolation"
        case .wideSpectrum: return "Wide Spectrum"
        default: return "Standard"
        }
    }

    func openKeyboardSettings() { open("x-apple.systempreferences:com.apple.Keyboard-Settings.extension") }

    private func open(_ s: String) { if let u = URL(string: s) { NSWorkspace.shared.open(u) } }

    // MARK: Dictation

    private func beginDictation() {
        guard phase == .idle || isNotice else { return }
        guard micGranted else { flash("Allow microphone access in Settings"); return }
        // While the model is still loading (it is prepared each time Toolbox starts), record anyway:
        // the transcription waits for the model, so nothing said is lost.
        guard modelStatus == .ready || modelStatus.isWorking else { flash("Speech model not ready"); return }
        stopWaiting()  // a new dictation replaces one still waiting for a text field (it stays in the notch)
        targetApp = NSWorkspace.shared.frontmostApplication?.localizedName
        do {
            try recorder.start()
            noticeTask?.cancel()
            level = 0
            levelHistory = Array(repeating: 0, count: Self.historyLength)
            phase = .listening
            chimes.play(chime, rising: true)
        } catch {
            flash("Couldn't start the microphone")
        }
    }

    private func endDictation() {
        guard phase == .listening else { return }
        let (samples, rate, duration) = recorder.stop()
        level = 0
        if duration < 0.3 { phase = .idle; return } // accidental tap
        phase = .transcribing
        chimes.play(chime, rising: false)
        let fillers = removeFillers, reps = replacements,
            gate = NearVoiceGate.threshold(nearVoice, voiceLevel: voiceLevel), restore = restoreClipboard, app = targetApp
        Task {
            do {
                let result = try await transcriber.transcribe(samples, sampleRate: rate, gateDB: gate)
                let raw = result.text
                Self.saveDebugClip(samples, rate: rate, transcript: raw)
                // Learn how loud the user's voice is, slowly, so one odd clip can't move it much.
                if !raw.isEmpty, let level = result.voiceLevel {
                    voiceLevel = voiceLevel * 0.85 + level * 0.15
                }
                var text = TextCleanup.process(raw, removeFillers: fillers, replacements: reps)
                guard !text.isEmpty else { flash("Didn't catch that"); return }
                let entry = Dictation(date: Date(), text: text.trimmingCharacters(in: .whitespaces),
                                      duration: duration, app: app)
                // Nowhere to type: keep it in the notch instead of pasting into nothing.
                if axGranted, TextInserter.focus() == .notText {
                    history.insert(entry, at: 0)
                    MurmurStore.save(history, "history.json")
                    keepUnplaced(entry)
                    waitForTextField(entry, restore: restore)
                    return
                }
                if let prev = TextInserter.precedingCharacter(), !prev.isWhitespace, !"([{\"'“‘/".contains(prev) {
                    text = " " + text
                }
                if axGranted {
                    TextInserter.insert(text, restoreClipboard: restore)
                } else {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
                history.insert(entry, at: 0)
                MurmurStore.save(history, "history.json")
                if axGranted { phase = .idle } else { flash("Copied — allow Accessibility to paste automatically") }
            } catch {
                flash("Transcription failed")
            }
        }
    }

    func cancelDictation() {
        guard phase == .listening else { return }
        _ = recorder.stop()
        level = 0
        phase = .idle
    }

    /// No text field when the dictation finished: for the next 30 seconds, type it into the first text
    /// field that gets focus. Esc, a new dictation, or the time running out leaves it in the notch instead.
    private func waitForTextField(_ entry: Dictation, restore: Bool) {
        stopWaiting()
        noticeTask?.cancel()
        // Say so briefly, then get out of the way: the notch stays usable while we wait.
        flash("Click a text field to insert · esc cancels")
        escMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return }  // Esc
            MainActor.assumeIsolated { self?.endWaiting("Kept in the notch") }
        }
        waitTask = Task { [weak self] in
            let deadline = Date().addingTimeInterval(Self.waitForFieldSeconds)
            while Date() < deadline {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, !Task.isCancelled else { return }
                // Anything but "plainly not a text field" counts: many apps (Chrome, Teams, Slack) only
                // ever report `.unknown`, and the normal dictation path pastes into those too.
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                      TextInserter.focus() != .notText else { continue }
                // Let the click that focused the field finish before pasting.
                if NSEvent.pressedMouseButtons != 0 { continue }
                do {
                    var text = entry.text
                    if let prev = TextInserter.precedingCharacter(), !prev.isWhitespace, !"([{\"'“‘/".contains(prev) {
                        text = " " + text
                    }
                    self.stopWaiting()
                    self.dismissUnplaced(entry)  // placed now; it stays in history
                    TextInserter.insert(text, restoreClipboard: restore)
                    if case .notice = self.phase { self.noticeTask?.cancel(); self.phase = .idle }
                    return
                }
            }
            self?.endWaiting("Kept in the notch")
        }
    }

    private func stopWaiting() {
        waitTask?.cancel()
        waitTask = nil
        if let escMonitor { NSEvent.removeMonitor(escMonitor) }
        escMonitor = nil
    }

    private func endWaiting(_ message: String) {
        guard waitTask != nil else { return }
        stopWaiting()
        flash(message)
    }

    private var isNotice: Bool { if case .notice = phase { return true }; return false }

    private func flash(_ message: String) {
        phase = .notice(message)
        noticeTask?.cancel()
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(2.2))
            if !Task.isCancelled, case .notice = phase { phase = .idle }
        }
    }

    /// Plays the start then stop chime, for choosing a style in Settings.
    func previewChime(_ style: ChimeStyle) {
        chimes.play(style, rising: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [chimes] in chimes.play(style, rising: false) }
    }

    /// Off by default. `defaults write dev.callum.murmur debugSaveClips -bool true` keeps each clip as a WAV in
    /// ~/Library/Application Support/Toolbox/Murmur/clips/ (newest 20), named with its transcript, for diagnosing
    /// mis-transcriptions.
    private static func saveDebugClip(_ samples: [Float], rate: Double, transcript: String) {
        guard UserDefaults.standard.bool(forKey: "debugSaveClips") else { return }
        let dir = MurmurStore.folder.appendingPathComponent("clips", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let label = transcript.isEmpty ? "(no speech)" : String(transcript.prefix(40))
        let safe = label.replacingOccurrences(of: "/", with: "-")
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else { return }
        buf.frameLength = buf.frameCapacity
        samples.withUnsafeBufferPointer { buf.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        let url = dir.appendingPathComponent("\(stamp) \(safe).wav")
        if let file = try? AVAudioFile(forWriting: url, settings: format.settings) { try? file.write(from: buf) }
        let all = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        for old in all.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }).dropFirst(20) {
            try? FileManager.default.removeItem(at: old)
        }
    }

    // MARK: Data

    func delete(_ d: Dictation) {
        history.removeAll { $0.id == d.id }
        MurmurStore.save(history, "history.json")
    }

    func clearHistory() {
        history = []
        MurmurStore.save(history, "history.json")
    }

    // MARK: Unplaced

    private func keepUnplaced(_ d: Dictation) {
        unplaced.insert(d, at: 0)
        trimUnplaced()
    }

    private func trimUnplaced() {
        if unplaced.count > unplacedLimit { unplaced = Array(unplaced.prefix(unplacedLimit)) }
        MurmurStore.save(unplaced, "unplaced.json")
    }

    /// Copies an unplaced dictation so you can paste it, and takes it off the list (it stays in history).
    func copyUnplaced(_ d: Dictation) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(d.text, forType: .string)
        dismissUnplaced(d)
    }

    func dismissUnplaced(_ d: Dictation) {
        unplaced.removeAll { $0.id == d.id }
        MurmurStore.save(unplaced, "unplaced.json")
    }

    func saveDictionary() { MurmurStore.save(replacements, "dictionary.json") }

    // MARK: Stats

    var totalWords: Int { history.reduce(0) { $0 + $1.words } }
    var averageWPM: Int {
        let mins = history.reduce(0) { $0 + $1.duration } / 60
        return mins > 0 ? Int((Double(totalWords) / mins).rounded()) : 0
    }
    /// Versus typing at 40 wpm.
    var minutesSaved: Int {
        let typing = Double(totalWords) / 40
        let speaking = history.reduce(0) { $0 + $1.duration } / 60
        return max(0, Int((typing - speaking).rounded()))
    }
    var dayStreak: Int {
        let cal = Calendar.current
        let days = Set(history.map { cal.startOfDay(for: $0.date) })
        var day = cal.startOfDay(for: Date())
        if !days.contains(day) { day = cal.date(byAdding: .day, value: -1, to: day)! }
        var n = 0
        while days.contains(day) { n += 1; day = cal.date(byAdding: .day, value: -1, to: day)! }
        return n
    }
}

extension DictationState.ModelStatus {
    var isWorking: Bool {
        switch self { case .downloading, .loading: return true; default: return false }
    }
}
