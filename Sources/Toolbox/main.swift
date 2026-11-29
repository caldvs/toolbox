import FluidAudio
import AppKit

if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), CommandLine.arguments.count > i + 1 {
    MainActor.assumeIsolated { Snapshot.run(to: URL(fileURLWithPath: CommandLine.arguments[i + 1])) }
    exit(0)
}

// `Toolbox --transcribe file.wav [v2|v3]` checks Murmur's speech recognition without the UI.
if CommandLine.arguments.count >= 3, CommandLine.arguments[1] == "--transcribe" {
    let url = URL(fileURLWithPath: CommandLine.arguments[2])
    let model = SpeechModel(rawValue: CommandLine.arguments.count > 3 ? CommandLine.arguments[3] : "v2") ?? .parakeetV2
    let done = DispatchSemaphore(value: 0)
    Task {
        do {
            // Transcribes while the model is still loading, as a dictation made right after launch does.
            let t = Transcriber(), start = Date()
            let load = Task { try await t.load(model) { _ in } }
            let samples = try AudioConverter().resampleAudioFile(url)
            print("TEXT: \(try await t.transcribe(samples, sampleRate: 16_000).text)")
            try await load.value
            print(String(format: "TIME: %.1f s including the model load", Date().timeIntervalSince(start)))
        } catch { print("ERROR: \(error)") }
        done.signal()
    }
    done.wait()
    exit(0)
}

if CommandLine.arguments.contains("--selftest") {
    exit(SelfTest.run() ? 0 : 1)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
