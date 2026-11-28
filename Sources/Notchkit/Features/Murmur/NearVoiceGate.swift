import Foundation

/// Keeps only the loud, close-up parts of a clip.
///
/// A voice right at the Mac's microphone is typically 15–25 dB louder than a TV or a conversation across the
/// room. Each 20 ms frame quieter than the threshold is treated as background and silenced, and the clip is
/// cropped to the near-voice region. The threshold is set relative to the user's own learned voice level, since
/// mic gain differs between Macs. The result is surrounded with clean silence, which Parakeet needs to decode
/// short words reliably (with room noise or under ~0.75 s of silence around a single word, it can return nothing).
enum NearVoiceGate {
    enum Strength: String, CaseIterable, Identifiable {
        case off, low, medium, high
        var id: String { rawValue }
        var title: String {
            switch self {
            case .off: return "Off"
            case .low: return "Low"
            case .medium: return "Medium"
            case .high: return "High"
            }
        }
        /// How far below your usual voice level a sound may be and still count as near.
        var marginDB: Float? {
            switch self {
            case .off: return nil
            case .low: return 24
            case .medium: return 18
            case .high: return 12
            }
        }
    }

    /// Typical loudness (90th-percentile frame level, dBFS) of a voice close to a Mac's built-in mic,
    /// used until Murmur has learned the user's own level from their dictations.
    static let defaultVoiceLevel: Float = -26

    /// Frame loudness a sound must reach to count as near, given the user's learned voice level.
    static func threshold(_ strength: Strength, voiceLevel: Float) -> Float? {
        guard let margin = strength.marginDB else { return nil }
        return min(max(voiceLevel - margin, -55), -24)
    }

    /// The loud end of a clip's speech (90th-percentile frame level), for learning the user's voice level.
    static func voiceLevel(of audio: [Float]) -> Float? {
        let levels = frameLevels(audio).filter { $0 > -60 }.sorted()
        guard levels.count >= minActiveFrames else { return nil }
        return levels[Int(Double(levels.count - 1) * 0.9)]
    }

    static let sampleRate = 16_000
    static let frame = 320                 // 20 ms
    static let before = 4, after = 10      // keep 80 ms before and 200 ms after loud frames (word edges, tails)
    static let minActiveFrames = 5         // ~100 ms of near sound, or it's a click
    static let edgePad = 16_000            // 1 s of silence either side: Parakeet drops some short words with less

    /// Per-frame loudness in dBFS.
    static func frameLevels(_ audio: [Float]) -> [Float] {
        stride(from: 0, to: audio.count, by: frame).map { start in
            let end = min(start + frame, audio.count)
            var sum: Float = 0
            for i in start..<end { sum += audio[i] * audio[i] }
            let rms = (sum / Float(max(1, end - start))).squareRoot()
            return 20 * log10(max(rms, 1e-7))
        }
    }

    /// 16 kHz mono audio in; the near-voice part padded with silence out, or nil if nothing near was heard.
    /// With `thresholdDB == nil` the clip is only padded (and still rejected if it's essentially silent).
    static func isolate(_ audio: [Float], thresholdDB: Float?) -> [Float]? {
        let levels = frameLevels(audio)
        // Even with the gate off, anything below -60 dBFS is silence/hiss.
        let threshold = thresholdDB ?? -60
        let loud = levels.map { $0 > threshold }
        guard loud.filter({ $0 }).count >= minActiveFrames else { return nil }

        var keep = [Bool](repeating: false, count: levels.count)
        for (i, isLoud) in loud.enumerated() where isLoud {
            for j in max(0, i - before)...min(levels.count - 1, i + after) { keep[j] = true }
        }
        guard let first = keep.firstIndex(of: true), let last = keep.lastIndex(of: true) else { return nil }

        var out = [Float](repeating: 0, count: edgePad)
        out.reserveCapacity(edgePad * 2 + (last - first + 1) * frame)
        for f in first...last {
            let start = f * frame, end = min(start + frame, audio.count)
            if keep[f] || thresholdDB == nil {
                out.append(contentsOf: audio[start..<end])
            } else {
                out.append(contentsOf: [Float](repeating: 0, count: end - start))
            }
        }
        out.append(contentsOf: [Float](repeating: 0, count: edgePad))
        return out
    }
}
