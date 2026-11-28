import AVFoundation

/// Start/stop sounds, synthesised in code: tiny, soft, and over in well under a quarter of a second.
/// The start sound sits a little higher than the stop sound, so you can tell them apart without thinking.
enum ChimeStyle: String, CaseIterable, Identifiable {
    case tap, click, snap, double, key, pop, hum, off

    var id: String { rawValue }
    var title: String {
        switch self {
        case .click: return "Click"
        case .tap: return "Tap"
        case .snap: return "Snap"
        case .double: return "Double click"
        case .key: return "Key"
        case .pop: return "Pop"
        case .hum: return "Hum"
        case .off: return "Off"
        }
    }
    var detail: String {
        switch self {
        case .click: return "A short, bright tick"
        case .tap: return "A soft, woody tap"
        case .snap: return "A crisp, airy snap"
        case .double: return "Two tiny ticks"
        case .key: return "Like a soft keyboard key"
        case .pop: return "A small bubble pop"
        case .hum: return "A brief low tone"
        case .off: return "No sound"
        }
    }
    var isClick: Bool { [.tap, .click, .snap, .double, .key].contains(self) }
}

enum Chimes {
    static let sampleRate = 44_100.0

    /// Mono samples in -1...1 for a style's start (`rising`) or stop sound.
    static func samples(_ style: ChimeStyle, rising: Bool) -> [Float] {
        let length: Double
        let sample: (Double) -> Double
        switch style {
        case .off:
            return []
        case .pop:
            // A soft "bloop": a sine whose pitch drops quickly, like a bubble.
            let (from, to) = rising ? (950.0, 620.0) : (720.0, 460.0)
            length = 0.09
            var phase = 0.0
            sample = { t in
                let f = to + (from - to) * exp(-t / 0.018)
                phase += 2 * .pi * f / sampleRate
                return sin(phase) * min(1, t / 0.002) * exp(-t / 0.022)
            }
        case .click:
            // A short, rounded tick: a damped high sine with a touch of its octave.
            let f = rising ? 2_300.0 : 1_700.0
            length = 0.025
            sample = { t in
                let env = min(1, t / 0.0006) * exp(-t / 0.0035)
                return (sin(2 * .pi * f * t) + 0.25 * sin(2 * .pi * f * 2 * t)) * env
            }
        case .tap:
            // Lower and woodier: a damped mid tone with a little noise for the knock.
            let f = rising ? 1_050.0 : 820.0
            length = 0.03
            var noise = Noise(seed: rising ? 11 : 12)
            sample = { t in
                let env = min(1, t / 0.0008) * exp(-t / 0.005)
                return (sin(2 * .pi * f * t) + 0.35 * noise.next() * exp(-t / 0.0015)) * env
            }
        case .snap:
            // A crisp burst of high, filtered noise, like fingertips on a desk.
            let f = rising ? 4_200.0 : 3_300.0
            length = 0.02
            var noise = Noise(seed: rising ? 21 : 22)
            var lp = 0.0
            sample = { t in
                lp += 0.35 * (noise.next() - lp)                 // soften the noise
                let env = min(1, t / 0.0003) * exp(-t / 0.0022)
                return (0.7 * lp * 2.5 + 0.5 * sin(2 * .pi * f * t)) * env
            }
        case .double:
            // Two tiny ticks 35 ms apart; the second is quieter.
            let f = rising ? 2_600.0 : 1_900.0
            length = 0.06
            sample = { t in
                func tick(_ t: Double) -> Double {
                    guard t >= 0 else { return 0 }
                    return sin(2 * .pi * f * t) * min(1, t / 0.0004) * exp(-t / 0.0022)
                }
                return tick(t) + 0.6 * tick(t - 0.035)
            }
        case .key:
            // A soft keyboard key: a high contact click over a low, muted "thock".
            let (hi, lo) = rising ? (3_000.0, 420.0) : (2_400.0, 330.0)
            length = 0.045
            var noise = Noise(seed: rising ? 31 : 32)
            sample = { t in
                let click = (sin(2 * .pi * hi * t) * 0.5 + noise.next() * 0.3) * exp(-t / 0.0012)
                let thock = sin(2 * .pi * lo * t) * exp(-t / 0.009) * min(1, t / 0.002)
                return click + 0.9 * thock
            }
        case .hum:
            // A brief, low, rounded tone that swells and fades.
            let f = rising ? 233.0 : 175.0
            length = 0.16
            sample = { t in
                let x = t / length
                let env = sin(.pi * min(1, x)) * sin(.pi * min(1, x))   // smooth in and out
                return (sin(2 * .pi * f * t) + 0.3 * sin(2 * .pi * f * 2 * t) + 0.08 * sin(2 * .pi * f * 3 * t)) * env
            }
        }
        var out = (0..<Int(length * sampleRate)).map { Float(sample(Double($0) / sampleRate)) }
        // Fade the last 5 ms so nothing ends with a click of its own.
        let fade = Int(0.005 * sampleRate)
        for i in 0..<min(fade, out.count) { out[out.count - 1 - i] *= Float(i) / Float(fade) }
        let peak = out.map(abs).max() ?? 1
        let scale: Float = peak > 0 ? 0.6 / peak : 1
        return out.map { $0 * scale }
    }

    /// Repeatable white noise (so every play of a sound is identical).
    fileprivate struct Noise {
        var state: UInt64
        init(seed: UInt64) { state = seed &* 6364136223846793005 &+ 1442695040888963407 }
        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(Int64(bitPattern: (state >> 11) << 11)) / Double(Int64.max)
        }
    }

    /// 16-bit mono PCM WAV file data.
    static func wav(_ samples: [Float]) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let bytes = UInt32(samples.count * 2)
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes)
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1)
        u32(UInt32(sampleRate)); u32(UInt32(sampleRate) * 2); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(bytes)
        for s in samples { u16(UInt16(bitPattern: Int16(max(-1, min(1, s)) * 32_767))) }
        return d
    }
}

/// Plays chimes with low latency; players are built once per style.
final class ChimePlayer {
    private var cache: [String: AVAudioPlayer] = [:]
    var volume: Float = 0.35

    func play(_ style: ChimeStyle, rising: Bool) {
        guard style != .off else { return }
        let key = "\(style.rawValue)-\(rising)"
        let player: AVAudioPlayer
        if let p = cache[key] {
            player = p
        } else {
            guard let p = try? AVAudioPlayer(data: Chimes.wav(Chimes.samples(style, rising: rising))) else { return }
            p.prepareToPlay()
            cache[key] = p
            player = p
        }
        player.volume = volume
        player.currentTime = 0
        player.play()
    }
}
