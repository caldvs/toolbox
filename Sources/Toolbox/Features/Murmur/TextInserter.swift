import AppKit
import ApplicationServices

/// Types text into whatever field has focus by pasting it, then restores the clipboard.
enum TextInserter {
    static func insert(_ text: String, restoreClipboard: Bool) {
        let pb = NSPasteboard.general
        let saved: [[NSPasteboard.PasteboardType: Data]] = restoreClipboard
            ? (pb.pasteboardItems ?? []).map { item in
                var d: [NSPasteboard.PasteboardType: Data] = [:]
                for t in item.types { if let data = item.data(forType: t) { d[t] = data } }
                return d
            }
            : []

        pb.clearContents()
        pb.setString(text, forType: .string)
        // Ask clipboard managers not to record this.
        pb.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        let ourChange = pb.changeCount

        let src = CGEventSource(stateID: .combinedSessionState)
        let vKey: CGKeyCode = 9
        let down = CGEvent(keyboardEventSource: src, virtualKey: vKey, keyDown: true)
        let up = CGEvent(keyboardEventSource: src, virtualKey: vKey, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)

        guard restoreClipboard else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            guard pb.changeCount == ourChange else { return } // user copied something new
            pb.clearContents()
            guard !saved.isEmpty else { return }
            let items = saved.map { dict -> NSPasteboardItem in
                let item = NSPasteboardItem()
                for (t, data) in dict { item.setData(data, forType: t) }
                return item
            }
            pb.writeObjects(items)
        }
    }

    /// Looks at the character just before the cursor in the focused field, when the app exposes it.
    static func precedingCharacter() -> Character? {
        let system = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let focusedRef, CFGetTypeID(focusedRef) == AXUIElementGetTypeID() else { return nil }
        let focused = focusedRef as! AXUIElement

        var valueRef: CFTypeRef?
        var rangeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(focused, kAXValueAttribute as CFString, &valueRef) == .success,
              let value = valueRef as? String,
              AXUIElementCopyAttributeValue(focused, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
              let rangeRef, CFGetTypeID(rangeRef) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(rangeRef as! AXValue, .cfRange, &range), range.location > 0 else { return nil }
        let ns = value as NSString
        guard range.location <= ns.length else { return nil }
        let r = ns.rangeOfComposedCharacterSequence(at: range.location - 1)
        return ns.substring(with: r).first
    }

    enum Focus: Equatable { case text, notText, unknown }

    /// Whether there's somewhere to type right now. Only says `.notText` when sure: nothing has focus at
    /// all, or the focused thing is plainly not editable (a button, list, picture…). Apps that don't
    /// describe themselves to accessibility (some Electron apps) come back `.unknown`, and we paste as before.
    static func focus() -> Focus {
        let first = rawFocus()
        // "Nothing focused" can also be a Chromium app that hasn't switched accessibility on yet.
        guard first.role == "AXWebArea" || first.role == "none" else { log(first); return first.focus }
        // Chromium and Electron apps (Claude, Teams, Slack, Chrome) hide what's inside a page from
        // accessibility until asked, so a focused text box reads as the whole web area. Ask, then look again.
        if let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            Thread.sleep(forTimeInterval: 0.08)
        }
        let second = rawFocus()
        log(second)
        // Still only a web area, or still "nothing focused" (the Claude app says that even with its text
        // box focused): can't tell, so paste, as for any app that doesn't say. Only Finder (the Desktop)
        // reporting nothing focused is trusted to mean there's nowhere to type.
        if second.role == "AXWebArea" { return .unknown }
        if second.role == "none" {
            return NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder" ? .notText : .unknown
        }
        return second.focus
    }

    private static func log(_ r: (focus: Focus, role: String)) {
        NSLog("Murmur focus: %@ (%@) in %@", "\(r.focus)", r.role,
              NSWorkspace.shared.frontmostApplication?.localizedName ?? "?")
    }

    private static func rawFocus() -> (focus: Focus, role: String) {
        let system = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focusedRef)
        if err == .noValue { return (.notText, "none") }
        guard err == .success, let focusedRef, CFGetTypeID(focusedRef) == AXUIElementGetTypeID() else { return (.unknown, "?") }
        let el = focusedRef as! AXUIElement

        var roleRef: CFTypeRef?
        AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &roleRef)
        let role = roleRef as? String ?? ""
        if ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"].contains(role) { return (.text, role) }

        // Rich editors and web fields: an editable value or a text cursor means text goes there.
        var settable: DarwinBoolean = false
        if AXUIElementIsAttributeSettable(el, kAXValueAttribute as CFString, &settable) == .success, settable.boolValue,
           !["AXSlider", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXIncrementor"].contains(role) { return (.text, role) }
        var rangeRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success { return (.text, role) }

        let notEditable: Set<String> = ["AXButton", "AXList", "AXOutline", "AXTable", "AXRow", "AXCell", "AXImage",
                                        "AXStaticText", "AXMenuItem", "AXMenuBarItem", "AXCheckBox", "AXRadioButton",
                                        "AXPopUpButton", "AXSlider", "AXTabGroup", "AXToolbar", "AXLink",
                                        "AXDisclosureTriangle", "AXBrowser", "AXColumn",
                                        // A web page or Finder window with no field selected (editable ones have a text cursor, caught above).
                                        "AXWebArea", "AXScrollArea"]
        return (notEditable.contains(role) ? .notText : .unknown, role)
    }

    static var accessibilityGranted: Bool { AXIsProcessTrusted() }

    static func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }
}
