import Foundation

enum TextCleanup {
    private static let fillers = try! NSRegularExpression(
        pattern: #"(?i)(^|[\s,])(?:um+|uh+|erm+|uhm+|hmm+|mhm)(?=[\s,.!?]|$)[,]?"#)

    static func process(_ raw: String, removeFillers: Bool, replacements: [Replacement]) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if removeFillers {
            let ns = text as NSString
            text = fillers.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: "$1")
            text = text.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
            text = text.replacingOccurrences(of: #"\s+([,.!?])"#, with: "$1", options: .regularExpression)
            text = text.replacingOccurrences(of: #"^[,\s]+"#, with: "", options: .regularExpression)
            text = text.trimmingCharacters(in: .whitespaces)
            if let first = text.first, first.isLowercase {
                text = first.uppercased() + text.dropFirst()
            }
        }
        for r in replacements where !r.from.trimmingCharacters(in: .whitespaces).isEmpty {
            let escaped = NSRegularExpression.escapedPattern(for: r.from.trimmingCharacters(in: .whitespaces))
            text = text.replacingOccurrences(of: "(?i)\\b\(escaped)\\b", with: NSRegularExpression.escapedTemplate(for: r.to), options: .regularExpression)
        }
        return text
    }

    static func wordCount(_ s: String) -> Int {
        s.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }
}
