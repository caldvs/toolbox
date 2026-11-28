import AppKit

/// Finds the real address behind a titled link.
///
/// Teams, SharePoint, Outlook and browsers put a hyperlink on the pasteboard as rich text or HTML
/// whose visible text is only a title ("Document", "Q3 plan.docx"), with the plain text set to that
/// title. Kept as-is, the title is useless later; this pulls out the URL underneath.
enum LinkExtractor {
    struct Link: Equatable {
        let url: URL
        /// The visible text, when it says something other than the address.
        let title: String?
    }

    /// The single link a copy stands for, or nil when it's ordinary text (no link, several links,
    /// a long passage that merely contains a link) or already the address itself.
    static func titledLink(text: String?, html: String?, rtf: Data?, url: String?) -> Link? {
        let plain = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !plain.isEmpty, Classifier.kind(for: plain) == .link { return nil }
        // A title is a short single line; a paragraph with a link in it stays text.
        if plain.count > 300 || plain.contains(where: \.isNewline) { return nil }

        var found: [(url: URL, title: String?)] = []
        func add(_ u: URL?, _ title: String?) {
            guard let u, isUseful(u), !found.contains(where: { $0.url == u }) else { return }
            found.append((u, title))
        }
        if let html { for a in anchors(inHTML: html) { add(a.url, a.title) } }
        if let rtf { for u in links(inRTF: rtf) { add(u, nil) } }
        if let url { add(URL(string: url.trimmingCharacters(in: .whitespacesAndNewlines)), nil) }

        guard found.count == 1, let only = found.first else { return nil }
        let title = plain.isEmpty ? only.title : plain
        return Link(url: only.url, title: title.flatMap { $0.isEmpty || $0 == only.url.absoluteString ? nil : $0 })
    }

    /// Reads the general pasteboard (or any pasteboard) the way `titledLink` needs.
    static func titledLink(on pb: NSPasteboard) -> Link? {
        titledLink(text: pb.string(forType: .string),
                   html: pb.string(forType: .html),
                   rtf: pb.data(forType: .rtf),
                   url: pb.string(forType: NSPasteboard.PasteboardType("public.url")))
    }

    static func isUseful(_ u: URL) -> Bool {
        guard let scheme = u.scheme?.lowercased() else { return false }
        if scheme == "http" || scheme == "https" { return u.host?.isEmpty == false }
        return scheme == "mailto" || scheme.hasPrefix("ms-")  // ms-word:, ms-excel: open in Office
    }

    /// `<a href="…">title</a>` pairs, with tags stripped and entities decoded from the title.
    static func anchors(inHTML html: String) -> [(url: URL, title: String?)] {
        let pattern = #"<a\b[^>]*?\bhref\s*=\s*(?:"([^"]*)"|'([^']*)')[^>]*>(.*?)</a\s*>"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return [] }
        let ns = html as NSString
        return re.matches(in: html, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            let hrefRange = m.range(at: 1).location != NSNotFound ? m.range(at: 1) : m.range(at: 2)
            guard hrefRange.location != NSNotFound,
                  let url = URL(string: decode(ns.substring(with: hrefRange)).trimmingCharacters(in: .whitespaces))
            else { return nil }
            let inner = ns.substring(with: m.range(at: 3))
                .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
            let title = decode(inner).trimmingCharacters(in: .whitespacesAndNewlines)
            return (url, title.isEmpty ? nil : title)
        }
    }

    static func links(inRTF rtf: Data) -> [URL] {
        guard let s = NSAttributedString(rtf: rtf, documentAttributes: nil) else { return [] }
        var urls: [URL] = []
        s.enumerateAttribute(.link, in: NSRange(location: 0, length: s.length)) { value, _, _ in
            if let u = value as? URL { urls.append(u) } else if let str = value as? String, let u = URL(string: str) { urls.append(u) }
        }
        return urls
    }

    private static func decode(_ s: String) -> String {
        var out = s
        for (entity, char) in [("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "), ("&amp;", "&")] {
            out = out.replacingOccurrences(of: entity, with: char)
        }
        return out
    }
}
