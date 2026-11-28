import AppKit
import Combine
import SwiftUI

private final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Owns the transparent window that sits over the notch, places it on the right screen,
/// and opens/closes the notch from the mouse position (hover, click, or a file drag).
final class NotchController {
    private static let panelSize = NSSize(width: 800, height: 340)

    private let panel: NotchPanel
    private let model: NotchModel
    private let settings: AppSettings
    private var screen: NSScreen?
    private var ticker: Timer?
    private var hoverSince: Date?
    private var clickMonitor: Any?
    private var bag = Set<AnyCancellable>()

    init(model: NotchModel, settings: AppSettings) {
        self.model = model
        self.settings = settings

        panel = NotchPanel(contentRect: NSRect(origin: .zero, size: Self.panelSize),
                           styleMask: [.borderless, .nonactivatingPanel],
                           backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        // Above the menu bar so the shape can sit flush with the notch.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        let host = NSHostingView(rootView: NotchRootView(model: model))
        host.sizingOptions = []
        panel.contentView = host

        place()
        panel.orderFrontRegardless()

        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        ticker = t

        // Global mouse monitors need no permission (only key monitors do).
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            self?.globalClick()
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in self?.place() }
        applyAppearance()
        settings.$appearance
            .dropFirst()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.applyAppearance() } }
            .store(in: &bag)
        DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main
        ) { [weak self] _ in self?.applyAppearance() }
        settings.$displayMode
            .dropFirst()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.place() } }
            .store(in: &bag)
    }

    /// Light or dark notch, from Settings → General → Appearance (and macOS, for "Match macOS").
    private func applyAppearance() {
        let light = settings.notchIsLight
        model.isLight = light
        model.isFrosted = settings.appearance == .frosted
        panel.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
    }

    private func targetScreen() -> NSScreen? {
        switch settings.displayMode {
        case .builtIn:
            return NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens.first
        case .mouse:
            let p = NSEvent.mouseLocation
            return NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) } ?? NSScreen.main
        }
    }

    /// Measures the notch (or makes up one on screens without) and pins the window to the top centre.
    private func place() {
        guard let s = targetScreen() else { return }
        screen = s
        if s.safeAreaInsets.top > 0, let left = s.auxiliaryTopLeftArea, let right = s.auxiliaryTopRightArea {
            model.hasNotch = true
            model.notchSize = CGSize(width: s.frame.width - left.width - right.width, height: s.safeAreaInsets.top)
        } else {
            model.hasNotch = false
            model.notchSize = CGSize(width: 150, height: max(24, s.frame.maxY - s.visibleFrame.maxY))
        }
        let size = Self.panelSize
        panel.setFrame(NSRect(x: s.frame.midX - size.width / 2, y: s.frame.maxY - size.height,
                              width: size.width, height: size.height), display: true)
    }

    /// A rect of `size` hanging from the top centre of the current screen, in screen coordinates.
    private func topRect(_ size: CGSize) -> NSRect {
        guard let s = screen else { return .zero }
        return NSRect(x: s.frame.midX - size.width / 2, y: s.frame.maxY - size.height,
                      width: size.width, height: size.height)
    }

    private var hotRect: NSRect {
        topRect(model.shapeSize).union(topRect(model.notchSize)).insetBy(dx: -4, dy: -4)
    }

    private func tick() {
        if settings.displayMode == .mouse, !model.isOpen, let s = targetScreen(), s != screen { place() }

        let mouse = NSEvent.mouseLocation
        panel.ignoresMouseEvents = !model.isOpen

        if model.isOpen {
            let keep = topRect(model.shapeSize).insetBy(dx: -14, dy: -14)
            if !keep.contains(mouse), !model.pinned { model.close() }
            return
        }

        // While Murmur's island has the notch it's hidden; opening it then would be an invisible
        // panel swallowing clicks.
        if model.suppressed { hoverSince = nil; return }
        let dragging = NSEvent.pressedMouseButtons & 1 != 0
        guard hotRect.contains(mouse), settings.openOnHover || dragging else {
            hoverSince = nil
            return
        }
        // A short dwell so sweeping the mouse across the top doesn't open it.
        let since = hoverSince ?? Date()
        hoverSince = since
        if Date().timeIntervalSince(since) > 0.12 {
            hoverSince = nil
            // Dragging a file onto the notch opens the feature that takes drops (the Shelf).
            let dropTab = dragging ? model.registry.active.first { $0.acceptsDrops }?.id : nil
            model.open(selecting: dropTab)
        }
    }

    private func globalClick() {
        guard !model.isOpen, !model.suppressed, hotRect.contains(NSEvent.mouseLocation) else { return }
        model.open()
    }
}
