import AppKit
import SwiftUI

final class CycleHUDModel: ObservableObject {
    @Published var clip: Clip?
    @Published var index = 0
    @Published var total = 0
    @Published var expanded = false
    /// +1 when stepping forward, -1 back; drives the slide direction.
    @Published var direction = 1
    @Published var notchWidth: CGFloat = 200
    @Published var notchHeight: CGFloat = 32
    @Published var isLight = false
}

/// The peek card shown while holding ⌘⇧ and tapping V. It grows out of the MacBook notch
/// (or the top centre of a screen without one) and never takes focus.
final class CycleHUDController {
    static let expandedWidth: CGFloat = 380
    static let bodyHeight: CGFloat = 92

    private let panel: NSPanel
    private let model = CycleHUDModel()
    /// Set by the clipboard feature from the notch's appearance.
    var isLight = false
    private let store: ClipStore

    init(store: ClipStore) {
        self.store = store
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 600, height: 320),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        // Above the menu bar, so it can sit flush with the notch.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.contentView = NSHostingView(rootView: NotchHUDView(model: model, store: store))
    }

    var isVisible: Bool { panel.isVisible }

    func show(index: Int) {
        model.isLight = isLight
        panel.appearance = NSAppearance(named: isLight ? .aqua : .darkAqua)
        guard store.clips.indices.contains(index) else { hide(); return }
        // Instant, no animation: cycling should feel immediate.
        if !panel.isVisible { place() }
        model.expanded = true
        model.clip = store.clips[index]
        model.index = index
        model.total = store.clips.count
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    func hide() {
        panel.orderOut(nil)
        model.expanded = false
    }

    /// Positions the window flush with the top of the screen under the mouse, centred on its notch.
    private func place() {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
        else { return }

        if screen.safeAreaInsets.top > 0,
           let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            model.notchHeight = screen.safeAreaInsets.top
            model.notchWidth = screen.frame.width - left.width - right.width
        } else {
            // No notch: start from a small pill the height of the menu bar.
            model.notchHeight = max(24, screen.frame.maxY - screen.visibleFrame.maxY)
            model.notchWidth = 180
        }

        let size = NSSize(width: Self.expandedWidth + 80, height: model.notchHeight + Self.bodyHeight + 40)
        panel.setFrame(NSRect(x: screen.frame.midX - size.width / 2,
                              y: screen.frame.maxY - size.height,
                              width: size.width, height: size.height),
                       display: false)
    }
}

// MARK: - View

private struct NotchHUDView: View {
    @ObservedObject var model: CycleHUDModel
    let store: ClipStore

    private let grey = Color.primary.opacity(0.55)

    var body: some View {
        let expanded = model.expanded
        let topFlare: CGFloat = 10
        let width = max(CycleHUDController.expandedWidth, model.notchWidth + topFlare * 2 + 40)
        let height = model.notchHeight + CycleHUDController.bodyHeight

        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                NotchShape(topRadius: topFlare, bottomRadius: 18)
                    .fill(Color.notchSurface)
                    .overlay(NotchShape(topRadius: topFlare, bottomRadius: 18)
                        .stroke(Color.black.opacity(model.isLight ? 0.1 : 0), lineWidth: 1))
                    .shadow(color: .black.opacity(0.3), radius: 10, y: 4)

                if expanded, let clip = model.clip {
                    content(clip)
                        .padding(.top, model.notchHeight + 4)
                        .padding(.horizontal, topFlare + 14)
                        .padding(.bottom, 10)
                }
            }
            .frame(width: width, height: height)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, model.isLight ? .light : .dark)
    }

    private func content(_ clip: Clip) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                icon(clip)
                Text("\(clip.sourceApp ?? "Unknown app") · \(clip.copiedAt.shortAge) ago")
                    .font(.system(size: 11))
                    .foregroundStyle(grey)
                    .lineLimit(1)
                Spacer()
                (Text("\(model.index + 1)").fontWeight(.semibold).foregroundColor(.primary)
                    + Text(" / \(model.total)").foregroundColor(grey))
                    .font(.system(size: 11).monospacedDigit())
            }

            body(clip)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
        }
        .foregroundStyle(.primary)
        .transaction { $0.animation = nil }
    }

    @ViewBuilder private func body(_ clip: Clip) -> some View {
        switch clip.kind {
        case .image:
            if let image = store.image(for: clip) {
                Image(nsImage: image).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        case .color:
            HStack(spacing: 10) {
                if let swatch = Color(cssHex: clip.text) {
                    RoundedRectangle(cornerRadius: 6).fill(swatch).frame(width: 36, height: 36)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.2)))
                }
                Text(clip.text).font(.system(size: 13, design: .monospaced))
            }
        default:
            Text(clip.text)
                .font(clip.kind == .code ? .system(size: 12, design: .monospaced) : .system(size: 13))
                .lineSpacing(1)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func icon(_ clip: Clip) -> some View {
        RoundedRectangle(cornerRadius: 4)
            .fill(Color.primary.opacity(0.12))
            .frame(width: 16, height: 16)
            .overlay {
                if clip.kind == .color, let swatch = Color(cssHex: clip.text) {
                    Circle().fill(swatch).frame(width: 8, height: 8)
                } else {
                    Image(systemName: clip.kind.symbol)
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.primary.opacity(0.85))
                }
            }
            .accessibilityHidden(true)
    }

    /// A window of up to 9 dots around the current position.
    private var dots: some View {
        let count = min(model.total, 9)
        let start = max(0, min(model.index - 4, model.total - count))
        return HStack(spacing: 5) {
            ForEach(0..<count, id: \.self) { i in
                let current = start + i == model.index
                Capsule()
                    .fill(current ? Color.primary : Color.primary.opacity(0.28))
                    .frame(width: current ? 16 : 5, height: 5)
            }
        }
        .accessibilityHidden(true)
    }
}
