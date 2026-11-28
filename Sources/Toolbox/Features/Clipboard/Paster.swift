import AppKit
import ApplicationServices

/// Puts a clip back on the pasteboard and sends ⌘V to the frontmost app.
final class Paster {
    private let store: ClipStore
    private let watcher: PasteboardWatcher
    private let settings: ClipboardSettings

    init(store: ClipStore, watcher: PasteboardWatcher, settings: ClipboardSettings) {
        self.store = store
        self.watcher = watcher
        self.settings = settings
    }

    func copy(_ clip: Clip, plain: Bool) {
        let pb = NSPasteboard.general
        pb.clearContents()
        if clip.kind == .image {
            if let data = try? Data(contentsOf: store.imageURL(clip)) {
                pb.setData(data, forType: .png)
                if let tiff = NSImage(data: data)?.tiffRepresentation { pb.setData(tiff, forType: .tiff) }
            }
        } else {
            if !plain, clip.hasRichText, let rtf = try? Data(contentsOf: store.richURL(clip)) {
                pb.setData(rtf, forType: .rtf)
            }
            pb.setString(clip.text, forType: .string)
        }
        watcher.markOwnWrite()
    }

    /// Copies the clip, then pastes it into whatever app is frontmost.
    /// Without Accessibility permission the clip is still copied, so ⌘V works by hand.
    func paste(_ clip: Clip, plain: Bool) {
        copy(clip, plain: plain)
        if settings.movePastedToTop { store.moveToTop(clip.id) }
        guard Paster.ensureAccessibility(prompt: true) else { return }
        // Give our panel or menu a moment to close so focus is back in the target app.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { Paster.sendCommandV() }
    }

    @discardableResult
    static func ensureAccessibility(prompt: Bool) -> Bool {
        if AXIsProcessTrusted() { return true }
        if prompt {
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        }
        return false
    }

    private static func sendCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let vKey: CGKeyCode = 9
        let down = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }
}
