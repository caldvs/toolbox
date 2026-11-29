import AppKit
import Combine
import SwiftUI

/// Murmur: hold fn anywhere, speak, let go, and the words are pasted where the cursor is.
/// Ported from the standalone Murmur app (~/Developer/murmur). Transcription runs on this Mac with
/// Parakeet through FluidAudio. While you dictate, the notch steps aside for Murmur's own island
/// (the waveform band under the camera), which is the design chosen for Murmur.
///
/// History and dictionary are in ~/Library/Application Support/Toolbox/Murmur (moved from the old app's Murmur folder).
final class MurmurFeature: Feature {
    let state: DictationState
    private var overlay: OverlayController?
    private var bag = Set<AnyCancellable>()

    init() {
        state = MainActor.assumeIsolated { DictationState() }
        super.init(id: "murmur", name: "Murmur", symbol: "waveform",
                   tint: Color(red: 0.42, green: 0.36, blue: 0.82),
                   summary: "Hold fn, speak, let go: your words are typed where the cursor is")
        state.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &bag)
    }

    override var closedBehaviour: String { "Waveform while you speak; a count when words had nowhere to go" }

    /// Shows in the closed notch while dictations are waiting for somewhere to go.
    override var isLive: Bool { MainActor.assumeIsolated { !state.unplaced.isEmpty } }
    override func compact() -> AnyView {
        AnyView(HStack(spacing: 4) {
            Image(systemName: "waveform").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.notchAccent)
            UnplacedBadge(state: state, short: true)
        })
    }
    override func splitWing() -> (left: AnyView, right: AnyView) {
        (AnyView(Image(systemName: "waveform").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.notchAccent)),
         AnyView(UnplacedBadge(state: state, short: false)))
    }

    override func start() {
        MainActor.assumeIsolated {
            overlay = OverlayController(state: state)
            // Hide the notch's own shape while Murmur's island is showing, so the two don't overlap.
            state.$phase.removeDuplicates().receive(on: RunLoop.main)
                .sink { [weak self] phase in self?.host?.suppressed = phase != .idle }
                .store(in: &bag)
        }
    }

    override func enabledDidChange(_ on: Bool) {
        MainActor.assumeIsolated { on ? state.start() : state.stop() }
    }

    override func content() -> AnyView { AnyView(MurmurOpenView(state: state)) }
    override func settingsView() -> AnyView? { AnyView(MurmurSettingsView(state: state)) }
}

// MARK: - Notch tab

private struct MurmurOpenView: View {
    @ObservedObject var state: DictationState

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            // Stats sit right under the status rather than pinned to the bottom edge.
            VStack(alignment: .leading, spacing: 14) {
                status
                stats
                Spacer(minLength: 0)
            }
            .frame(width: 280, alignment: .leading)

            Rectangle().fill(Color.primary.opacity(0.1)).frame(width: 1)

            recent
        }
    }

    /// What's needed before fn works, or the hint to use it.
    @ViewBuilder private var status: some View {
        if !state.micGranted {
            fix("Murmur needs the microphone", "Allow", state.requestMicrophone)
        } else if !state.axGranted {
            fix("Allow Accessibility so fn works everywhere", "Allow", state.requestAccessibility)
        } else if !state.globeKeyFree {
            fix("Set “Press 🌐 key to” to Do Nothing", "Open", state.openKeyboardSettings)
        } else {
            VStack(alignment: .leading, spacing: 3) {
                Text("Hold fn to dictate").font(.system(size: 15, weight: .semibold))
                Text(modelLine).font(.system(size: 11.5)).foregroundStyle(.primary.opacity(0.55))
            }
        }
    }

    private var modelLine: String {
        switch state.modelStatus {
        case .ready: return "\(state.model.title) ready · on this Mac"
        case .downloading(let p): return p > 0 ? "Downloading speech model… \(Int(p * 100))%" : "Getting the speech model…"
        case .loading: return "Loading speech model…"
        case .failed: return "Speech model failed to load"
        case .idle: return "Speech model not loaded"
        }
    }

    private func fix(_ text: String, _ button: String, _ action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text).font(.system(size: 13, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            Button(button, action: action).buttonStyle(PillButtonStyle(primary: true))
        }
    }

    private var stats: some View {
        let today = state.history.filter { Calendar.current.isDateInToday($0.date) }
        return HStack(spacing: 18) {
            stat("\(today.reduce(0) { $0 + $1.words })", "words today")
            stat("\(state.averageWPM)", "wpm")
            stat("\(state.minutesSaved)", "min saved")
            stat("\(state.dayStreak)", state.dayStreak == 1 ? "day" : "days")
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.system(size: 17, weight: .semibold).monospacedDigit())
            Text(label).font(.system(size: 10.5)).foregroundStyle(.primary.opacity(0.55))
        }
    }

    @ViewBuilder private var recent: some View {
        if !state.unplaced.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Not typed anywhere · click to copy")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(.primary.opacity(0.55))
                let rows = VStack(alignment: .leading, spacing: 6) {
                    ForEach(state.unplaced) { d in UnplacedRow(dictation: d, state: state) }
                }
                if state.unplaced.count > 3 {
                    ScrollView(.vertical, showsIndicators: false) { rows }
                } else {
                    rows
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if state.history.isEmpty {
            VStack(spacing: 4) {
                Text("Nothing dictated yet").font(.system(size: 13, weight: .medium))
                Text("Hold fn in any text field, speak, then let go.")
                    .font(.system(size: 11.5)).foregroundStyle(.primary.opacity(0.55))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("Recent · click to copy")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(.primary.opacity(0.55))
                ForEach(state.history.prefix(3)) { d in
                    DictationRow(dictation: d)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// "2 to place" next to the notch while dictations are waiting.
private struct UnplacedBadge: View {
    @ObservedObject var state: DictationState
    let short: Bool
    var body: some View {
        Text(short ? "\(state.unplaced.count)" : "\(state.unplaced.count) to place")
            .font(.system(size: 12, weight: .semibold))
            .lineLimit(1)
            .accessibilityLabel("\(state.unplaced.count) dictations had nowhere to go")
    }
}

/// A dictation that had nowhere to go. Click to copy it (and clear it); × to dismiss.
private struct UnplacedRow: View {
    let dictation: Dictation
    @ObservedObject var state: DictationState

    var body: some View {
        HStack(spacing: 6) {
            Button { state.copyUnplaced(dictation) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(dictation.text).font(.system(size: 12.5)).lineLimit(1)
                    Text([dictation.date.formatted(date: .omitted, time: .shortened), dictation.app].compactMap { $0 }
                        .joined(separator: " · "))
                        .font(.system(size: 10.5)).foregroundStyle(.primary.opacity(0.5))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Copy, then paste it where you want it")
            Button { state.dismissUnplaced(dictation) } label: {
                Image(systemName: "xmark").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.primary.opacity(0.5))
                    .frame(width: 20, height: 20).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Dismiss")
        }
        .padding(.leading, 10).padding(.trailing, 4).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.notchAccent.opacity(0.16)))
    }
}

/// One recent dictation; click to copy it again.
private struct DictationRow: View {
    let dictation: Dictation
    @StateObject private var flash = CopyFlash()

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(dictation.text, forType: .string)
            flash.show()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(dictation.text).font(.system(size: 12.5)).lineLimit(1)
                Text(flash.on ? "Copied" : meta)
                    .font(.system(size: 10.5))
                    .foregroundStyle(flash.on ? Color.notchAccent : Color.primary.opacity(0.5))
            }
            .padding(.horizontal, 10).padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(0.07)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Copy")
    }

    private var meta: String {
        let time = dictation.date.formatted(date: Calendar.current.isDateInToday(dictation.date) ? .omitted : .abbreviated,
                                            time: .shortened)
        return [time, dictation.app].compactMap { $0 }.joined(separator: " · ")
    }
}

private final class CopyFlash: ObservableObject {
    @Published var on = false
    func show() {
        on = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.on = false }
    }
}

// MARK: - Settings

private final class DictionaryDraft: ObservableObject {
    @Published var from = ""
    @Published var to = ""
    @Published var confirmClear = false
}

private struct MurmurSettingsView: View {
    @ObservedObject var state: DictationState
    @StateObject private var draft = DictionaryDraft()

    var body: some View {
        Form {
            Section("Permissions") {
                permission("Microphone", state.micGranted, state.requestMicrophone)
                permission("Accessibility (to see fn and paste)", state.axGranted, state.requestAccessibility)
                permission("fn key free (“Press 🌐 key to: Do Nothing”)", state.globeKeyFree, state.openKeyboardSettings)
            }

            Section {
                Picker("Speech model", selection: Binding(get: { state.model }, set: { if state.model != $0 { state.model = $0 } })) {
                    ForEach(SpeechModel.allCases) { m in Text(m.title).tag(m) }
                }
                Text(state.model.detail).font(.callout).foregroundStyle(.secondary)
            } footer: {
                Text("Models download once, then run on the Neural Engine. Nothing you say leaves this Mac.")
                    .font(.callout).foregroundStyle(.secondary)
            }

            Section("Dictation") {
                Toggle("Remove filler words (“um”, “uh”)", isOn: $state.removeFillers)
                Picker("Sound", selection: Binding(get: { state.chime }, set: { state.chime = $0; state.previewChime($0) })) {
                    ForEach(ChimeStyle.allCases) { s in Text("\(s.title) — \(s.detail)").tag(s) }
                }
                Toggle("Keep my clipboard", isOn: $state.restoreClipboard)
                Text("Murmur pastes your words, then puts back what you'd copied.")
                    .font(.callout).foregroundStyle(.secondary)
            }

            Section {
                Stepper("Keep up to \(state.unplacedLimit) \(state.unplacedLimit == 1 ? "dictation" : "dictations")",
                        value: $state.unplacedLimit, in: 1...10)
                if !state.unplaced.isEmpty {
                    LabeledContent("Waiting now", value: "\(state.unplaced.count)")
                }
            } header: {
                Text("When there's nowhere to type")
            } footer: {
                Text("If no text field is selected when you let go of fn, the words are kept in the Murmur tab instead of being lost. Click one there to copy it. The oldest drops off past the limit; everything stays in history.")
                    .font(.callout).foregroundStyle(.secondary)
            }

            Section {
                Picker("Ignore distant voices", selection: $state.nearVoice) {
                    ForEach(NearVoiceGate.Strength.allCases) { s in Text(s.title).tag(s) }
                }
                .pickerStyle(.segmented)
                Text("Only types speech close to the Mac, so a TV or people across the room are left out. Turn it down if quiet speech gets missed.")
                    .font(.callout).foregroundStyle(.secondary)
                Toggle("Voice isolation", isOn: $state.voiceIsolation)
                if state.voiceIsolation {
                    LabeledContent("Mic Mode: \(state.micModeName)") {
                        Button("Mic Mode…", action: state.showMicModes)
                    }
                }
            } header: {
                Text("Background noise")
            }

            Section {
                HStack {
                    TextField("Heard as", text: $draft.from, prompt: Text("cloud code"))
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    TextField("Write as", text: $draft.to, prompt: Text("Claude Code"))
                    Button("Add", action: addReplacement)
                        .disabled(draft.from.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .labelsHidden()
                ForEach(state.replacements) { r in
                    HStack {
                        Text(r.from).foregroundStyle(.secondary)
                        Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
                        Text(r.to)
                        Spacer()
                        Button {
                            state.replacements.removeAll { $0.id == r.id }
                            state.saveDictionary()
                        } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless)
                        .help("Remove")
                    }
                }
            } header: {
                Text("Dictionary")
            } footer: {
                Text("Names, jargon and spellings Murmur gets wrong. When it hears the left, it types the right.")
                    .font(.callout).foregroundStyle(.secondary)
            }

            Section("History") {
                LabeledContent("Dictations", value: "\(state.history.count)")
                HStack {
                    Button("Show data folder") { NSWorkspace.shared.open(MurmurStore.folder) }
                    Button("Clear history…") { draft.confirmClear = true }
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Delete all dictation history?", isPresented: $draft.confirmClear) {
            Button("Delete all", role: .destructive) { state.clearHistory() }
        } message: {
            Text("This can't be undone.")
        }
    }

    private func permission(_ title: String, _ ok: Bool, _ fix: @escaping () -> Void) -> some View {
        LabeledContent {
            if ok {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                Button("Fix", action: fix)
            }
        } label: {
            Text(title)
        }
    }

    private func addReplacement() {
        let f = draft.from.trimmingCharacters(in: .whitespaces), t = draft.to.trimmingCharacters(in: .whitespaces)
        guard !f.isEmpty else { return }
        state.replacements.insert(Replacement(from: f, to: t.isEmpty ? f : t), at: 0)
        state.saveDictionary()
        draft.from = ""; draft.to = ""
    }
}
