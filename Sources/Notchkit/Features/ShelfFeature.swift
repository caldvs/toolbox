import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Drop any file on the notch to hold it for later; drag it back out when you need it.
/// The shelf only remembers where files are, it never moves them.
final class ShelfFeature: Feature {
    @Published private(set) var items: [URL]

    init() {
        let saved = UserDefaults.standard.stringArray(forKey: "shelfItems") ?? []
        items = saved.map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
        super.init(id: "shelf", name: "Shelf", symbol: "tray.full",
                   tint: Color(red: 0.08, green: 0.5, blue: 0.24),
                   summary: "Somewhere to park files until you need them")
    }

    override var isLive: Bool { !items.isEmpty }
    override var acceptsDrops: Bool { true }
    override var closedBehaviour: String { "Shows a count while holding files" }

    override func content() -> AnyView { AnyView(ShelfOpenView(shelf: self)) }
    override func compact() -> AnyView { AnyView(ShelfCount(shelf: self)) }
    override func splitWing() -> (left: AnyView, right: AnyView) {
        (AnyView(Image(systemName: "tray.full").font(.system(size: 13, weight: .semibold))),
         AnyView(ShelfNumber(shelf: self)))
    }

    override func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            accepted = true
            _ = provider.loadObject(ofClass: URL.self) { [weak self] url, _ in
                guard let url else { return }
                DispatchQueue.main.async { self?.add(url) }
            }
        }
        return accepted
    }

    func add(_ url: URL) {
        guard !items.contains(url) else { return }
        items.insert(url, at: 0)
        save()
    }

    func remove(_ url: URL) {
        items.removeAll { $0 == url }
        save()
    }

    func clear() {
        items = []
        save()
    }

    private func save() { UserDefaults.standard.set(items.map(\.path), forKey: "shelfItems") }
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
        .accessibilityLabel("\(shelf.items.count) files on the shelf")
    }
}

private struct DropZone: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 14)
            .strokeBorder(Color.primary.opacity(0.25), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            .overlay(
                Text("Drop files here to hold them for later")
                    .font(.system(size: 12))
                    .foregroundStyle(.primary.opacity(0.55))
                    .multilineTextAlignment(.center)
                    .padding(12)
            )
    }
}

private struct ShelfOpenView: View {
    @ObservedObject var shelf: ShelfFeature

    var body: some View {
        if shelf.items.isEmpty {
            DropZone()
        } else {
            HStack(spacing: 12) {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 6) {
                        ForEach(shelf.items, id: \.self) { url in
                            ShelfChip(url: url, shelf: shelf)
                        }
                    }
                }
                VStack(spacing: 8) {
                    DropZone()
                    Button("Clear shelf") { shelf.clear() }.buttonStyle(PillButtonStyle())
                }
                .frame(width: 200)
            }
        }
    }
}

private struct ShelfChip: View {
    let url: URL
    @ObservedObject var shelf: ShelfFeature

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable().frame(width: 24, height: 24)
            Text(url.lastPathComponent).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            Text(sizeText).font(.system(size: 11)).foregroundStyle(.primary.opacity(0.5))
            Button { shelf.remove(url) } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(Color.primary.opacity(0.12)))
            }
            .buttonStyle(.plain)
            .help("Remove from shelf")
            .accessibilityLabel("Remove \(url.lastPathComponent) from shelf")
        }
        .padding(.horizontal, 10)
        .frame(height: 38)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.08)))
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
    }

    private var sizeText: String {
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}
