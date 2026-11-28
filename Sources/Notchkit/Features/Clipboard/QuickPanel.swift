import AppKit
import SwiftUI

// MARK: - Model

final class QuickPanelModel: ObservableObject {
    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", text = "Text", links = "Links", code = "Code", images = "Images", pinned = "Pinned"
        var id: String { rawValue }

        func includes(_ clip: Clip) -> Bool {
            switch self {
            case .all: return true
            case .text: return clip.kind == .text || clip.kind == .color
            case .links: return clip.kind == .link
            case .code: return clip.kind == .code
            case .images: return clip.kind == .image
            case .pinned: return clip.pinned
            }
        }
    }

    @Published var query = ""
    @Published var filter: Filter = .all
    @Published var selectedID: UUID?
    @Published var focusToken = UUID()

    let store: ClipStore
    var onPaste: ((Clip, Bool) -> Void)?
    var onClose: (() -> Void)?

    init(store: ClipStore) { self.store = store }

    var results: [Clip] {
        store.clips.filter { filter.includes($0) && $0.matches(query) }
    }

    var selected: Clip? {
        let r = results
        return r.first { $0.id == selectedID } ?? r.first
    }

    func reset() {
        query = ""
        filter = .all
        selectedID = store.clips.first?.id
        focusToken = UUID()
    }

    func move(_ delta: Int) {
        let r = results
        guard !r.isEmpty else { return }
        let i = r.firstIndex { $0.id == selected?.id } ?? 0
        selectedID = r[max(0, min(r.count - 1, i + delta))].id
    }

    func paste(_ clip: Clip?, plain: Bool) {
        guard let clip else { return }
        onPaste?(clip, plain)
    }

    func togglePin(_ clip: Clip?) {
        guard let clip else { return }
        store.togglePin(clip.id)
    }

    func delete(_ clip: Clip?) {
        guard let clip else { return }
        let r = results
        if let i = r.firstIndex(of: clip) {
            let next = i + 1 < r.count ? r[i + 1] : (i > 0 ? r[i - 1] : nil)
            selectedID = next?.id
        }
        store.delete(clip.id)
    }

    /// Keyboard handling for the panel. Returns true when the key was used.
    func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch event.keyCode {
        case 125: move(1); return true                                         // ↓
        case 126: move(-1); return true                                        // ↑
        case 36, 76: paste(selected, plain: flags.contains(.option)); return true // ↩
        case 53: onClose?(); return true                                       // esc
        case 51 where flags.contains(.command): delete(selected); return true  // ⌘⌫
        default: break
        }
        if flags == .command, let ch = event.charactersIgnoringModifiers?.lowercased() {
            if ch == "p" { togglePin(selected); return true }
            if let n = Int(ch), (1...9).contains(n) {
                let r = results
                if n <= r.count { paste(r[n - 1], plain: false) }
                return true
            }
        }
        return false
    }
}

// MARK: - Window

final class KeyPanel: NSPanel {
    var keyHandler: ((NSEvent) -> Bool)?
    override var canBecomeKey: Bool { true }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, keyHandler?(event) == true { return }
        super.sendEvent(event)
    }
}

final class QuickPanelController: NSObject, NSWindowDelegate {
    private let panel: KeyPanel
    private let model: QuickPanelModel

    init(store: ClipStore, paster: Paster) {
        model = QuickPanelModel(store: store)
        panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 800, height: 500),
                         styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
                         backing: .buffered, defer: true)
        super.init()

        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            panel.standardWindowButton(button)?.isHidden = true
        }
        panel.isMovableByWindowBackground = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.appearance = NSAppearance(named: .aqua)
        panel.backgroundColor = .white
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: QuickPanelView(model: model, store: store))
        panel.keyHandler = { [weak self] event in self?.model.handleKey(event) ?? false }

        model.onClose = { [weak self] in self?.close() }
        model.onPaste = { [weak self] clip, plain in
            self?.close()
            paster.paste(clip, plain: plain)
        }
    }

    var isVisible: Bool { panel.isVisible }

    func show() {
        model.reset()
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            let size = panel.frame.size
            panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2,
                                         y: frame.midY - size.height / 2 + frame.height * 0.08))
        }
        panel.makeKeyAndOrderFront(nil)
    }

    func close() { panel.orderOut(nil) }

    func windowDidResignKey(_ notification: Notification) { close() }
}

// MARK: - Views

struct QuickPanelView: View {
    @ObservedObject var model: QuickPanelModel
    @ObservedObject var store: ClipStore
    @FocusState private var searchFocused: Bool

    var body: some View {
        let results = model.results
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Theme.muted)
                TextField("Search \(store.clips.count) clips", text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 17))
                    .focused($searchFocused)
                    .onChange(of: model.query) { _, _ in model.selectedID = model.results.first?.id }
                KeyChip(text: "⌃⌘V")
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            Divider().overlay(Theme.hairline)

            HStack(spacing: 6) {
                ForEach(QuickPanelModel.Filter.allCases) { f in
                    let on = model.filter == f
                    Button {
                        model.filter = f
                        model.selectedID = model.results.first?.id
                    } label: {
                        Text(f.rawValue)
                            .font(.system(size: 13, weight: on ? .semibold : .regular))
                            .foregroundStyle(on ? Color.white : Color(hex: 0x3B3F4A))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .background(on ? Theme.ink : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider().overlay(Theme.hairline)

            HStack(spacing: 0) {
                ClipList(model: model, results: results)
                    .frame(width: 350)
                Divider().overlay(Theme.hairline)
                if let clip = model.selected {
                    ClipPreview(clip: clip, store: store, model: model)
                } else {
                    Text(store.clips.isEmpty ? "Nothing copied yet.\nCopy something and it’ll show up here." : "No clips match.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxHeight: .infinity)

            Divider().overlay(Theme.hairline)

            HStack(spacing: 18) {
                Text("↑↓ move"); Text("↩ paste"); Text("⌥↩ plain text"); Text("⌘P pin"); Text("⌘⌫ delete")
                Spacer()
                Text("esc close")
            }
            .font(.system(size: 12))
            .foregroundStyle(Theme.muted)
            .padding(.horizontal, 18)
            .padding(.vertical, 9)
            .background(Theme.footer)
        }
        .foregroundStyle(Theme.ink)
        .frame(width: 800, height: 500)
        .background(Color.white)
        .onAppear { searchFocused = true }
        .onChange(of: model.focusToken) { _, _ in searchFocused = true }
    }
}

private struct ClipList: View {
    @ObservedObject var model: QuickPanelModel
    let results: [Clip]

    var body: some View {
        let selectedID = model.selected?.id
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(results.enumerated()), id: \.element.id) { index, clip in
                        ClipRow(clip: clip, index: index, selected: clip.id == selectedID)
                            .id(clip.id)
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) { model.paste(clip, plain: false) }
                            .onTapGesture { model.selectedID = clip.id }
                    }
                }
                .padding(6)
            }
            .onChange(of: model.selectedID) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
    }
}

private struct ClipRow: View {
    let clip: Clip
    let index: Int
    let selected: Bool

    var body: some View {
        HStack(spacing: 10) {
            KindIcon(clip: clip)
            VStack(alignment: .leading, spacing: 2) {
                Text(clip.title)
                    .font(clip.kind == .code ? Theme.mono : .system(size: 13.5))
                    .lineLimit(1)
                    .truncationMode(.tail)
                HStack(spacing: 4) {
                    if clip.pinned {
                        Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(Color(hex: 0xB45309))
                    }
                    Text("\(clip.sourceApp ?? "Unknown app") · \(clip.copiedAt.shortAge)")
                }
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 4)
            if index < 9 {
                Text("⌘\(index + 1)").font(.system(size: 11.5)).foregroundStyle(Theme.muted)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(minHeight: 44)
        .background(selected ? Theme.selection : Color.clear, in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct ClipPreview: View {
    let clip: Clip
    let store: ClipStore
    @ObservedObject var model: QuickPanelModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(clip.kind.label.uppercased())
                    .font(.system(size: 12, weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(Theme.muted)
                Spacer()
                if clip.pinned {
                    Text("Pinned")
                        .font(.system(size: 12))
                        .foregroundStyle(Color(hex: 0xB45309))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color(hex: 0xFEF3C7), in: RoundedRectangle(cornerRadius: 6))
                }
            }

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(16)
                .background(Theme.well, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.hairline))

            HStack(alignment: .top) {
                meta("Copied from", clip.sourceApp ?? "Unknown app")
                meta("When", "\(clip.copiedAt.shortAge) ago")
                meta("Size", clip.sizeLabel)
            }

            HStack(spacing: 8) {
                Button { model.paste(clip, plain: false) } label: {
                    Text("Paste ↩").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                Button { model.paste(clip, plain: true) } label: {
                    Text("Plain text ⌥↩").font(.system(size: 13))
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
                }
                .buttonStyle(.plain)
                .disabled(clip.kind == .image)
                iconButton(clip.pinned ? "pin.slash" : "pin", label: clip.pinned ? "Unpin clip" : "Pin clip") {
                    model.togglePin(clip)
                }
                iconButton("trash", label: "Delete clip") { model.delete(clip) }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 18)
    }

    @ViewBuilder private var content: some View {
        switch clip.kind {
        case .image:
            if let image = store.image(for: clip) {
                Image(nsImage: image).resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text("Image file is missing.").foregroundStyle(Theme.muted)
            }
        case .color:
            VStack(alignment: .leading, spacing: 12) {
                if let swatch = Color(cssHex: clip.text) {
                    RoundedRectangle(cornerRadius: 8).fill(swatch).frame(height: 120)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border, lineWidth: 0.5))
                }
                Text(clip.text).font(Theme.mono).textSelection(.enabled)
            }
        default:
            ScrollView {
                Text(clip.text)
                    .font(clip.kind == .code ? Theme.mono : .system(size: 14))
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func meta(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 12)).foregroundStyle(Theme.muted)
            Text(value).font(.system(size: 13)).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func iconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 40, height: 36)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
    }
}
