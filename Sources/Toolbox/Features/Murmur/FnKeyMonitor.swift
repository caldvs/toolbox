import AppKit

/// Watches the fn / Globe key system-wide. Hold to talk; pressing any other key
/// while fn is held (fn+arrow, fn+F-keys...) cancels so normal shortcuts still work.
final class FnKeyMonitor {
    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?
    var onCancel: (() -> Void)?

    private var monitors: [Any] = []
    private var fnDown = false
    private var cancelled = false
    private let fnKeyCode: UInt16 = 63

    func start() {
        stop()
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] e in self?.handle(e) }) {
            monitors.append(g)
        }
        if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in self?.handle(e); return e }) {
            monitors.append(l)
        }
    }

    func stop() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
    }

    private func handle(_ e: NSEvent) {
        switch e.type {
        case .flagsChanged: flagsChanged(keyCode: e.keyCode, flags: e.modifierFlags)
        case .keyDown: keyDown()
        default: break
        }
    }

    /// Exposed for tests.
    func flagsChanged(keyCode: UInt16, flags rawFlags: NSEvent.ModifierFlags) {
        let flags = rawFlags.intersection(.deviceIndependentFlagsMask)
        let others = flags.subtracting([.function, .capsLock])
        if keyCode == fnKeyCode {
            let down = flags.contains(.function)
            if down && !fnDown {
                fnDown = true
                // fn combined with another modifier is a shortcut, not dictation.
                cancelled = !others.isEmpty
                if !cancelled { onPress?() }
            } else if !down && fnDown {
                fnDown = false
                if !cancelled { onRelease?() }
                cancelled = false
            }
        } else if fnDown && !cancelled && !others.isEmpty {
            cancelled = true
            onCancel?()
        }
    }

    /// Exposed for tests.
    func keyDown() {
        if fnDown && !cancelled {
            cancelled = true
            onCancel?()
        }
    }
}
