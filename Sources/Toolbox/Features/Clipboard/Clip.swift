import Foundation

enum ClipKind: String, Codable, CaseIterable {
    case text, link, code, color, image

    var label: String {
        switch self {
        case .text: return "Text"
        case .link: return "Link"
        case .code: return "Code"
        case .color: return "Color"
        case .image: return "Image"
        }
    }

    var symbol: String {
        switch self {
        case .text: return "text.alignleft"
        case .link: return "link"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .color: return "paintpalette"
        case .image: return "photo"
        }
    }
}

struct Clip: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: ClipKind
    /// The copied text. For images, empty.
    var text: String
    var hasRichText = false
    var imageWidth: Int?
    var imageHeight: Int?
    var sourceApp: String?
    var sourceBundleID: String?
    var copiedAt = Date()
    var pinned = false
    var byteSize = 0
    /// For a link copied as titled text (Teams, SharePoint): the title it was shown as. `text` holds the URL.
    var linkTitle: String?

    /// First non-empty line, for lists and menus.
    var title: String {
        if kind == .image { return "Image \(imageWidth ?? 0) × \(imageHeight ?? 0)" }
        if kind == .link, let linkTitle { return "\(linkTitle) · \(Clip.shortURL(text))" }
        let lines = text.components(separatedBy: .newlines)
        let first = lines.first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        return first.trimmingCharacters(in: .whitespaces)
    }

    var sizeLabel: String {
        switch kind {
        case .image: return ByteCountFormatter.string(fromByteCount: Int64(byteSize), countStyle: .file)
        case .color: return "Color"
        default:
            let n = text.count
            return n == 1 ? "1 char" : "\(n.formatted()) chars"
        }
    }

    func matches(_ query: String) -> Bool {
        if query.isEmpty { return true }
        return title.localizedCaseInsensitiveContains(query)
            || text.localizedCaseInsensitiveContains(query)
            || (sourceApp ?? "").localizedCaseInsensitiveContains(query)
    }

    /// "contoso.sharepoint.com/sites/team/Doc.docx": the address without the scheme or a trailing slash.
    static func shortURL(_ s: String) -> String {
        var t = s
        for p in ["https://", "http://"] where t.hasPrefix(p) { t.removeFirst(p.count) }
        if t.hasPrefix("www.") { t.removeFirst(4) }
        if t.hasSuffix("/") { t.removeLast() }
        return t
    }
}

enum Classifier {
    static func kind(for raw: String) -> ClipKind {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.range(of: #"^#(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$"#, options: .regularExpression) != nil {
            return .color
        }
        if t.range(of: #"^(rgb|rgba|hsl|hsla)\([^)]*\)$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return .color
        }
        if !t.contains(where: \.isWhitespace),
           let url = URL(string: t),
           let scheme = url.scheme?.lowercased(),
           ["http", "https", "ftp", "mailto", "file"].contains(scheme) {
            return .link
        }
        if looksLikeCode(t) { return .code }
        return .text
    }

    static func looksLikeCode(_ t: String) -> Bool {
        let lines = t.components(separatedBy: .newlines)
        let lower = t.lowercased()

        if lines.count == 1 {
            let shell = ["git ", "npm ", "npx ", "yarn ", "pnpm ", "brew ", "cd ", "ls ", "sudo ", "swift ", "cargo ",
                         "docker ", "kubectl ", "curl ", "./", "python ", "python3 ", "pip ", "make ", "ssh ",
                         "export ", "echo ", "grep ", "rm ", "mkdir ", "xcodebuild ", "go ", "node "]
            if shell.contains(where: { lower.hasPrefix($0) }) { return true }
            let sql = ["select ", "insert into ", "update ", "delete from ", "create table ", "alter table "]
            if sql.contains(where: { lower.hasPrefix($0) }) && t.hasSuffix(";") { return true }
        }

        var score = 0
        // Keywords only count alongside code punctuation, so a sentence like "let it go and return
        // later" stays text.
        let keywords = ["func ", "def ", "class ", "const ", "let ", "var ", "import ", "return "]
        let symbols = ["=>", "->", "#include", "</", "/>", "();", "){", ") {", "::", "&&", "||"]
        let hasCodePunctuation = t.contains(where: { "{}();=<>[]".contains($0) })
        if hasCodePunctuation { for m in keywords where t.contains(m) { score += 1 } }
        for m in symbols where t.contains(m) { score += 1 }

        if lines.count > 1 {
            let codeEnds = lines.filter {
                let l = $0.trimmingCharacters(in: .whitespaces)
                return l.hasSuffix(";") || l.hasSuffix("{") || l.hasSuffix("}") || l.hasSuffix(":")
            }.count
            if codeEnds * 3 >= lines.count { score += 2 }
            if lines.contains(where: { $0.hasPrefix("    ") || $0.hasPrefix("\t") }) { score += 1 }
        }
        return score >= 2
    }
}

extension Date {
    /// "12s", "4m", "3h", "2d"
    var shortAge: String {
        let s = max(1, Int(-timeIntervalSinceNow))
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m" }
        if s < 86_400 { return "\(s / 3600)h" }
        return "\(s / 86_400)d"
    }
}
