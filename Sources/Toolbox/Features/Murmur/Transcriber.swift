import Foundation
import FluidAudio

enum SpeechModel: String, CaseIterable, Identifiable {
    case parakeetV2 = "v2"
    case parakeetV3 = "v3"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .parakeetV2: return "Parakeet v2"
        case .parakeetV3: return "Parakeet v3"
        }
    }
    var detail: String {
        switch self {
        case .parakeetV2: return "English only. The most accurate choice for English."
        case .parakeetV3: return "25 European languages, detected automatically."
        }
    }
    var version: AsrModelVersion {
        switch self {
        case .parakeetV2: return .v2
        case .parakeetV3: return .v3
        }
    }
}

/// Runs NVIDIA Parakeet TDT on-device via FluidAudio (CoreML / Neural Engine).
actor Transcriber {
    private var manager: AsrManager?
    private var loaded: SpeechModel?
    private var vad: VadManager?
    private let converter = AudioConverter()

    /// The load in progress, so a dictation made while the model is still loading can wait for it.
    private var loading: Task<Void, Error>?

    var isReady: Bool { manager != nil }

    func load(_ model: SpeechModel, progress: @escaping @Sendable (Double) -> Void) async throws {
        if loaded == model, manager != nil { return }
        let task = Task { try await self.loadNow(model, progress: progress) }
        loading = task
        defer { if loading == task { loading = nil } }
        try await task.value
    }

    /// Waits for a load in progress. Returns at once when the model is ready or nothing is loading.
    func waitUntilLoaded() async throws {
        if manager == nil, let loading { try await loading.value }
    }

    private func loadNow(_ model: SpeechModel, progress: @escaping @Sendable (Double) -> Void) async throws {
        manager = nil
        let models = try await AsrModels.downloadAndLoad(
            version: model.version,
            progressHandler: { p in progress(p.fractionCompleted) }
        )
        let m = AsrManager(config: .default)
        try await m.loadModels(models)
        manager = m
        loaded = model
        // Silero voice-activity detection (small, cached by FluidAudio). If it fails to load,
        // dictation still works, just without the no-speech guard.
        if vad == nil { vad = try? await VadManager() }
        // Warm up both models so the first real dictation is fast.
        var state = TdtDecoderState.make(decoderLayers: await m.decoderLayerCount)
        _ = try? await m.transcribe([Float](repeating: 0, count: 16_000), decoderState: &state)
        if let vad { _ = try? await Self.speechDuration([Float](repeating: 0, count: 16_000), vad: vad) }
    }

    /// Transcribes a clip. Returns "" when there's no near, real speech in it: Parakeet otherwise tends to
    /// invent a word ("Yeah.") from key clicks, breaths or room noise, and would happily type a TV in the background.
    /// `gateDB` is the near-voice threshold (see `NearVoiceGate.threshold`); nil keeps everything above silence.
    func transcribe(_ samples: [Float], sampleRate: Double, gateDB: Float? = nil) async throws -> Transcript {
        try await waitUntilLoaded()
        guard let manager else { return Transcript(text: "", voiceLevel: nil) }
        let audio = sampleRate == 16_000 ? samples : try converter.resample(samples, from: sampleRate)
        // Keep only close-up sound, cropped and surrounded by clean silence.
        guard let isolated = NearVoiceGate.isolate(audio, thresholdDB: gateDB) else {
            return Transcript(text: "", voiceLevel: nil)
        }
        if let vad, try await Self.speechDuration(isolated, vad: vad) < Self.minSpeech {
            return Transcript(text: "", voiceLevel: nil)
        }
        var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        let result = try await manager.transcribe(isolated, decoderState: &state)
        return Transcript(text: result.text, voiceLevel: NearVoiceGate.voiceLevel(of: isolated))
    }

    /// CoreML compiles the model into `<name>.tmp.<pid>_<n>.bundle` under the app's cache folder and renames it
    /// when done. A launch quit mid-compile leaves that folder (about 425 MB) behind, never reused, so remove the
    /// ones whose process is gone. Returns how many were removed.
    @discardableResult
    nonisolated static func removeAbandonedCompiles(
        in root: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName)
            .appendingPathComponent("com.apple.e5rt.e5bundlecache"),
        isRunning: (Int32) -> Bool = { kill($0, 0) == 0 || errno == EPERM }
    ) -> Int {
        let fm = FileManager.default
        guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey]) else { return 0 }
        var removed = 0
        for case let url as URL in walker {
            guard walker.level <= 3 else { walker.skipDescendants(); continue }
            let name = url.lastPathComponent
            guard name.hasSuffix(".bundle"), let r = name.range(of: ".tmp.") else { continue }
            walker.skipDescendants()
            let pidText = name[r.upperBound...].prefix { $0.isNumber }
            guard let pid = Int32(pidText), pid != getpid(), !isRunning(pid) else { continue }
            if (try? fm.removeItem(at: url)) != nil { removed += 1 }
        }
        return removed
    }

    struct Transcript {
        var text: String
        /// Loudness of the speech that was kept, for learning the user's voice level.
        var voiceLevel: Float?
    }

    /// Shorter than this and it's not a word anyone meant to dictate.
    static let minSpeech: TimeInterval = 0.2

    static func speechDuration(_ audio16k: [Float], vad: VadManager) async throws -> TimeInterval {
        try await vad.segmentSpeech(audio16k).reduce(0) { $0 + $1.duration }
    }
}
