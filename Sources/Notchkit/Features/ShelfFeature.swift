import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// One thing on the shelf: a file (by its location; the shelf never moves files) or a web link.
struct ShelfItem: Codable, Hashable {
    var url: URL
    /// For links: the title it was shown as (a Teams/SharePoint document name), if any.
    var title: String?
    var isLink: Bool { !url.isFileURL }
    var name: String { isLink ? (title ?? Clip.shortURL(url.absoluteString)) : url.lastPathComponent }
}

/// Drop files or links on the notch, or paste a link, to hold them for later; drag them back out when you need them.
final class ShelfFeature: Feature {
    @Published private(set) var items: [ShelfItem]
    @Published var hovered: URL?
    /// The item just copied, shown with a tick for a moment.
    @Published var justCopied: URL?
    private static let key = "shelfItems2"

    init() {
        let saved: [ShelfItem]
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let decoded = try? JSONDecoder().decode([ShelfItem].self, from: data) {
            saved = decoded
        } else {
            // Before links: a list of file paths.
            saved = (UserDefaults.standard.stringArray(forKey: "shelfItems") ?? []).map { ShelfItem(url: URL(fileURLWithPath: $0)) }
        }
        items = saved.filter { $0.isLink || FileManager.default.fileExists(atPath: $0.url.path) }
        super.init(id: "shelf", name: "Shelf", symbol: "tray.full",
                   tint: Color(red: 0.08, green: 0.5, blue: 0.24),
                   summary: "Somewhere to park files and links until you need them")
    }

    override var isLive: Bool { !items.isEmpty }
    override var acceptsDrops: Bool { true }
    override var closedBehaviour: String { "Shows a count while holding anything" }

    override func content() -> AnyView { AnyView(ShelfOpenView(shelf: self)) }
    override func compact() -> AnyView { AnyView(ShelfCount(shelf: self)) }
    override func splitWing() -> (left: AnyView, right: AnyView) {
        (AnyView(Image(systemName: "tray.full").font(.system(size: 13, weight: .semibold))),
         AnyView(ShelfNumber(shelf: self)))
    }

    /// Files, links, and titled links dragged from Teams, SharePoint or a browser (their real URL is kept).
    override func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                accepted = true
                _ = provider.loadObject(ofClass: URL.self) { [weak self] url, _ in
                    guard let url else { return }
                    DispatchQueue.main.async { self?.add(ShelfItem(url: url)) }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.html.identifier) {
                accepted = true
                provider.loadDataRepresentation(forTypeIdentifier: UTType.html.identifier) { [weak self] data, _ in
                    let html = data.flatMap { String(data: $0, encoding: .utf8) }
                    if let link = LinkExtractor.titledLink(text: nil, html: html, rtf: nil, url: nil) {
                        DispatchQueue.main.async { self?.add(ShelfItem(url: link.url, title: link.title)) }
                    } else {
                        self?.loadPlainLink(provider)
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier)
                        || provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                accepted = true
                loadPlainLink(provider)
            }
        }
        return accepted
    }

    private func loadPlainLink(_ provider: NSItemProvider) {
        let title = provider.suggestedName
        if provider.canLoadObject(ofClass: URL.self) {
            _ = provider.loadObject(ofClass: URL.self) { [weak self] url, _ in
                guard let url, LinkExtractor.isUseful(url) else { return }
                DispatchQueue.main.async { self?.add(ShelfItem(url: url, title: title)) }
            }
        } else if provider.canLoadObject(ofClass: String.self) {
            _ = provider.loadObject(ofClass: String.self) { [weak self] text, _ in
                let t = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard let url = URL(string: t), LinkExtractor.isUseful(url) else { return }
                DispatchQueue.main.async { self?.add(ShelfItem(url: url)) }
            }
        }
    }

    /// Adds what's on the clipboard: copied files, a titled link (its real URL), or a plain address.
    /// Returns false when there's nothing it can hold.
    @discardableResult
    func addFromClipboard() -> Bool {
        let pb = NSPasteboard.general
        if let files = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !files.isEmpty {
            files.reversed().forEach { add(ShelfItem(url: $0)) }
            return true
        }
        if let link = LinkExtractor.titledLink(on: pb) {
            add(ShelfItem(url: link.url, title: link.title))
            return true
        }
        let t = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if Classifier.kind(for: t) == .link, let url = URL(string: t), LinkExtractor.isUseful(url) {
            add(ShelfItem(url: url))
            return true
        }
        return false
    }

    /// `--snapshot` only: show these items without saving them.
    func showForSnapshot(_ items: [ShelfItem]) { self.items = items }

    func add(_ item: ShelfItem) {
        if let i = items.firstIndex(where: { $0.url == item.url }) {
            // Same link again: move it up, keep the better title.
            var existing = items.remove(at: i)
            existing.title = item.title ?? existing.title
            items.insert(existing, at: 0)
        } else {
            items.insert(item, at: 0)
        }
        save()
    }

    func remove(_ item: ShelfItem) {
        items.removeAll { $0.url == item.url }
        save()
    }

    func clear() {
        items = []
        save()
    }

    /// Puts an item on the clipboard so ⌘V pastes it: a file as the file itself (Finder, Mail, Slack, Teams
    /// take it as an attachment), a link as its URL plus rich text that shows its title again.
    func copy(_ item: ShelfItem) {
        let pb = NSPasteboard.general
        pb.clearContents()
        if item.isLink {
            if let rtf = PasteboardWatcher.linkRTF(LinkExtractor.Link(url: item.url, title: item.title)) {
                pb.setData(rtf, forType: .rtf)
            }
            pb.setString(item.url.absoluteString, forType: .string)
        } else {
            pb.writeObjects([item.url as NSURL])
        }
        justCopied = item.url
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
            if self?.justCopied == item.url { self?.justCopied = nil }
        }
    }

    func open(_ item: ShelfItem) { NSWorkspace.shared.open(item.url) }

    func reveal(_ item: ShelfItem) { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }

    private func save() {
        if let data = try? JSONEncoder().encode(items) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}

private struct ShelfNumber: View {
    @ObservedObject var shelf: ShelfFeature
    var body: some View {
        Text("\(shelf.items.count)").font(.system(size: 13, weight: .semibold)).monospacedDigit()
    }
}

private struct ShelfCount: View {
    @ObservedObject var shelf: ShelfFeature
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "tray.full").font(.system(size: 12, weight: .semibold))
            ShelfNumber(shelf: shelf)
        }
        .accessibilityLabel("\(shelf.items.count) on the shelf")
    }
}

private struct DropZone: View {
    @ObservedObject var shelf: ShelfFeature
    var compact = false

    var body: some View {
        RoundedRectangle(cornerRadius: 14)
            .strokeBorder(Color.primary.opacity(0.25), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            .overlay(
                VStack(spacing: 8) {
                    Text(compact ? "Drop files or links" : "Drop files or links here to hold them for later")
                        .font(.system(size: 12))
                        .foregroundStyle(.primary.opacity(0.55))
                        .multilineTextAlignment(.center)
                    Button("Paste") { if !shelf.addFromClipboard() { NSSound.beep() } }
                        .buttonStyle(PillButtonStyle())
                        .help("Add the copied file or link (a Teams or SharePoint link keeps its real address)")
                }
                .padding(12)
            )
    }
}

private struct ShelfOpenView: View {
    @ObservedObject var shelf: ShelfFeature

    var body: some View {
        if shelf.items.isEmpty {
            DropZone(shelf: shelf)
        } else {
            HStack(spacing: 12) {
                let rows = VStack(spacing: 6) {
                    ForEach(shelf.items, id: \.self) { item in
                        ShelfChip(item: item, shelf: shelf)
                    }
                }
                // Three rows fit; only scroll past that (also, offscreen renders can't draw scroll views).
                if shelf.items.count > 3 {
                    ScrollView(.vertical, showsIndicators: false) { rows }
                } else {
                    VStack(spacing: 0) { rows; Spacer(minLength: 0) }
                }
                VStack(spacing: 8) {
                    DropZone(shelf: shelf, compact: true)
                    Button("Clear shelf") { shelf.clear() }.buttonStyle(PillButtonStyle())
                }
                .frame(width: 200)
            }
        }
    }
}

private struct ShelfChip: View {
    let item: ShelfItem
    @ObservedObject var shelf: ShelfFeature

    var body: some View {
        let hovering = shelf.hovered == item.url
        HStack(spacing: 10) {
            icon.frame(width: 24, height: 24)
            Text(item.name)
                .font(.system(size: 12))
                .foregroundStyle(item.isLink ? AnyShapeStyle(Color.notchAccent) : AnyShapeStyle(.primary))
                .lineLimit(1)
                .truncationMode(item.isLink ? .tail : .middle)
            Spacer(minLength: 4)
            if shelf.justCopied == item.url {
                Label("Copied · ⌘V to paste", systemImage: "checkmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.notchAccent)
                    .fixedSize()
            } else if hovering {
                HStack(spacing: 4) {
                    round("arrow.up.forward.app", item.isLink ? "Open in browser" : "Open") { shelf.open(item) }
                    if !item.isLink { round("folder", "Show in Finder") { shelf.reveal(item) } }
                    round("xmark", "Remove \(item.name) from shelf") { shelf.remove(item) }
                }
            } else {
                Text(detail).font(.system(size: 11)).foregroundStyle(.primary.opacity(0.5)).lineLimit(1)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 38)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(hovering ? 0.12 : 0.08)))
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { shelf.hovered = item.url } else if shelf.hovered == item.url { shelf.hovered = nil }
        }
        .onTapGesture { shelf.copy(item) }
        .help(item.isLink ? "\(item.url.absoluteString)\nClick to copy, drag to use" : "Click to copy, drag to use")
        .onDrag {
            item.isLink ? NSItemProvider(object: item.url as NSURL) : (NSItemProvider(contentsOf: item.url) ?? NSItemProvider())
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Copy") { shelf.copy(item) }
    }

    @ViewBuilder private var icon: some View {
        if item.isLink {
            Image(systemName: "link")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.notchAccent)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.notchAccent.opacity(0.14)))
        } else {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path)).resizable()
        }
    }

    /// A file's size, or a link's site.
    private var detail: String {
        if item.isLink { return item.url.host.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 } ?? "Link" }
        let bytes = (try? item.url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    private func round(_ symbol: String, _ label: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: symbol).font(.system(size: 9, weight: .bold))
                .frame(width: 20, height: 20)
                .background(Circle().fill(Color.primary.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}
