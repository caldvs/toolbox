import AVFoundation
import Accelerate

/// Captures microphone audio into a mono Float buffer at the device's native rate.
final class AudioRecorder {
    private var engine: AVAudioEngine?
    private var samples: [Float] = []
    private let lock = NSLock()
    private(set) var sampleRate: Double = 48_000
    private var startedAt = Date()

    /// Use Apple's voice processing (echo cancellation, noise suppression, and the Voice Isolation mic mode
    /// when the user picks it). Takes effect on the next recording.
    var voiceProcessing = false

    /// Called on the audio thread with a 0...1 level for each buffer.
    var onLevel: ((Float) -> Void)?

    enum RecorderError: LocalizedError {
        case noInput
        var errorDescription: String? { "No microphone input is available." }
    }

    func start() throws {
        lock.lock(); samples.removeAll(keepingCapacity: true); lock.unlock()

        let engine = AVAudioEngine()
        let input = engine.inputNode
        if voiceProcessing {
            do {
                try input.setVoiceProcessingEnabled(true)
                // Don't turn the user's other audio down while they dictate.
                input.voiceProcessingOtherAudioDuckingConfiguration =
                    AVAudioVoiceProcessingOtherAudioDuckingConfiguration(enableAdvancedDucking: false, duckingLevel: .min)
            } catch {
                NSLog("Murmur: voice processing unavailable: \(error.localizedDescription)")
            }
        }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw RecorderError.noInput }
        sampleRate = format.sampleRate
        let channels = Int(format.channelCount)

        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self, let data = buffer.floatChannelData else { return }
            let n = Int(buffer.frameLength)
            guard n > 0 else { return }
            var mono = [Float](repeating: 0, count: n)
            if channels == 1 {
                mono.withUnsafeMutableBufferPointer { dst in
                    dst.baseAddress!.update(from: data[0], count: n)
                }
            } else {
                for c in 0..<channels {
                    vDSP_vadd(mono, 1, data[c], 1, &mono, 1, vDSP_Length(n))
                }
                var scale = 1 / Float(channels)
                vDSP_vsmul(mono, 1, &scale, &mono, 1, vDSP_Length(n))
            }
            var rms: Float = 0
            vDSP_rmsqv(mono, 1, &rms, vDSP_Length(n))
            // Map roughly -55dB...-10dB onto 0...1.
            let db = 20 * log10(max(rms, 1e-6))
            let level = min(max((db + 55) / 45, 0), 1)

            self.lock.lock(); self.samples.append(contentsOf: mono); self.lock.unlock()
            self.onLevel?(level)
        }

        engine.prepare()
        try engine.start()
        self.engine = engine
        startedAt = Date()
    }

    /// Stops capture and returns the recorded audio.
    func stop() -> (samples: [Float], sampleRate: Double, duration: TimeInterval) {
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil
        lock.lock(); let out = samples; samples = []; lock.unlock()
        return (out, sampleRate, Date().timeIntervalSince(startedAt))
    }
}
