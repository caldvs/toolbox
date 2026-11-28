import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }

    /// Parses "#RGB", "#RRGGBB" or "#RRGGBBAA".
    init?(cssHex string: String) {
        var s = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.hasPrefix("#") else { return nil }
        s.removeFirst()
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        guard s.count == 6 || s.count == 8, let v = UInt64(s, radix: 16) else { return nil }
        let hasAlpha = s.count == 8
        let rgb = hasAlpha ? v >> 8 : v
        let alpha = hasAlpha ? Double(v & 0xFF) / 255 : 1
        self.init(.sRGB,
                  red: Double((rgb >> 16) & 0xFF) / 255,
                  green: Double((rgb >> 8) & 0xFF) / 255,
                  blue: Double(rgb & 0xFF) / 255,
                  opacity: alpha)
    }
}

enum Theme {
    static let accent = Color(hex: 0x2563EB)
    static let ink = Color(hex: 0x1C1D21)
    static let muted = Color(hex: 0x5E6372)
    static let hairline = Color(hex: 0xECEEF1)
    static let border = Color(hex: 0xD5D8DE)
    static let well = Color(hex: 0xF6F7F9)
    static let selection = Color(hex: 0xE8EFFD)
    static let chip = Color(hex: 0xF1F2F5)
    static let footer = Color(hex: 0xFAFBFC)
    static let mono = Font.system(size: 13, design: .monospaced)

    static func tint(_ kind: ClipKind) -> (fg: Color, bg: Color) {
        switch kind {
        case .text, .color: return (Color(hex: 0x3B3F4A), Color(hex: 0xEEF0F4))
        case .link: return (Color(hex: 0x1D4ED8), Color(hex: 0xE0EAFF))
        case .code: return (Color(hex: 0x0F766E), Color(hex: 0xE7F5EF))
        case .image: return (Color(hex: 0x7C3AED), Color(hex: 0xF3E8FF))
        }
    }
}

/// Square icon tile for a clip's kind; colours show their own swatch.
struct KindIcon: View {
    let clip: Clip
    var size: CGFloat = 28

    var body: some View {
        let tint = Theme.tint(clip.kind)
        RoundedRectangle(cornerRadius: size / 4)
            .fill(tint.bg)
            .frame(width: size, height: size)
            .overlay {
                if clip.kind == .color, let swatch = Color(cssHex: clip.text) {
                    Circle().fill(swatch).frame(width: size / 2, height: size / 2)
                        .overlay(Circle().stroke(Theme.border, lineWidth: 0.5))
                } else {
                    Image(systemName: clip.kind.symbol)
                        .font(.system(size: size * 0.45, weight: .semibold))
                        .foregroundStyle(tint.fg)
                }
            }
            .accessibilityHidden(true)
    }
}

struct KeyChip: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(Theme.muted)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Theme.chip, in: RoundedRectangle(cornerRadius: 6))
    }
}
