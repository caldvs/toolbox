import AppKit
import Combine
import Carbon.HIToolbox
import SwiftUI
import UniformTypeIdentifiers

/// Clipboard history, brought over from the standalone Stash app. History, shortcuts and
/// behaviour are unchanged:
/// - ⌘⇧V shows the top clip at once; tap V again while holding ⌘⇧ to step, release to paste.
///   ⌘⇧←/→ step, ⌘⇧⌫ removes, ⌘⇧esc cancels. Stepping back from the newest clip doesn't wrap (tink).
/// - ⌃⌘V opens the quick paste panel.
/// Data is in ~/Library/Application Support/Toolbox/Clipboard (moved from the old Stash app's folder, so history carries over).
final class ClipboardFeature: Feature {
    let clipSettings = ClipboardSettings()
    private(set) lazy var store = ClipStore(settings: clipSettings)
    private(set) lazy var watcher = PasteboardWatcher(store: store, settings: clipSettings)
    private(set) lazy var paster = Paster(store: store, watcher: watcher, settings: clipSettings)
    private var quickPanel: QuickPanelController!
    private var cycleHUD: CycleHUDController!

    @Published var hovered: UUID?
    /// The clip just copied from the notch tab, shown with a tick until the notch closes.
    @Published var justCopied: UUID?

    private var mainHotKey: HotKey?
    private var panelHotKey: HotKey?
    private var pruneTimer: Timer?

    private var pressCount = 0
    private var cycleIndex = 0
    private var cycleCancelled = false
    /// Where the last cycle stopped; a new cycle within 10 s starts there.
    private var cycleMemory = CycleMemory()
    private var cycleKeys: [HotKey] = []
    private var modifierTimer: Timer?

    init() {
        super.init(id: "clipboard", name: "Clipboard", symbol: "doc.on.clipboard",
                   tint: Color(red: 0.15, green: 0.39, blue: 0.92),
                   summary: "Everything you’ve copied recently, ready to paste again")
    }


    override var closedBehaviour: String { "Card on ⌘⇧V" }

    override func start() {
        quickPanel = QuickPanelController(store: store, paster: paster)
        cycleHUD = CycleHUDController(store: store)
        // Redraw the notch tab when history changes.
        store.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
    }

    private var bag = Set<AnyCancellable>()

    override func enabledDidChange(_ on: Bool) {
        if on { activate() } else { deactivate() }
    }

    private func activate() {
        guard mainHotKey == nil else { return }
        watcher.start()
        mainHotKey = HotKey(keyCode: kVK_ANSI_V, modifiers: cmdKey | shiftKey) { [weak self] in
            self?.mainHotKeyPressed()
        }
        if mainHotKey == nil { NSLog("Toolbox: could not register ⌘⇧V; another app may already use it.") }
        panelHotKey = HotKey(keyCode: kVK_ANSI_V, modifiers: cmdKey | controlKey) { [weak self] in
            self?.togglePanel()
        }
        if panelHotKey == nil { NSLog("Toolbox: could not register ⌃⌘V; another app may already use it.") }
        store.prune()
        let t = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in self?.store.prune() }
        RunLoop.main.add(t, forMode: .common)
        pruneTimer = t
        // Ask for Accessibility up front so the first paste works.
        Paster.ensureAccessibility(prompt: true)
    }

    private func deactivate() {
        watcher.stop()
        mainHotKey?.unregister(); mainHotKey = nil
        panelHotKey?.unregister(); panelHotKey = nil
        pruneTimer?.invalidate(); pruneTimer = nil
        quickPanel?.close()
    }

    override func content() -> AnyView { AnyView(ClipboardOpenView(clipboard: self)) }
    override func settingsView() -> AnyView? { AnyView(ClipboardSettingsView(clipboard: self, settings: clipSettings)) }

    // MARK: Actions used by the notch tab

    func paste(_ clip: Clip) {
        host?.close()
        paster.paste(clip, plain: false)
    }

    /// Clicking a clip in the notch tab: put it on the clipboard so ⌘V pastes it wherever you are.
    /// Shows a tick, then closes the notch (unless it's pinned) out of the way of the paste.
    func copyForPaste(_ clip: Clip) {
        paster.copy(clip, plain: false)
        justCopied = clip.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, self.justCopied == clip.id else { return }
            if self.host?.pinned != true { self.host?.close() }
            self.justCopied = nil
            if self.clipSettings.movePastedToTop { self.store.moveToTop(clip.id) }
        }
    }

    func togglePanel() {
        if quickPanel.isVisible { quickPanel.close() } else { host?.close(); quickPanel.show() }
    }

    func confirmClearHistory() {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Clear clipboard history?"
        alert.informativeText = "This removes every clip except pinned ones. It can’t be undone."
        alert.addButton(withTitle: "Clear")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        if alert.runModal() == .alertFirstButtonReturn { store.clear() }
    }

    // MARK: ⌘⇧V cycle (as in Stash, plus CycleMemory: a cycle started within 10 s of the last starts where it stopped)

    private func mainHotKeyPressed() {
        if quickPanel.isVisible { quickPanel.close() }
        pressCount += 1
        if pressCount == 1 {
            beginCycle()
            if !store.clips.isEmpty { showCard(cycleIndex) }
        } else {
            step(1)
        }
    }

    private func showCard(_ index: Int) {
        host?.close()
        host?.suppressed = true
        cycleHUD.isLight = host?.isLight ?? false
        cycleHUD.show(index: index)
    }

    private func hideCard() {
        cycleHUD.hide()
        host?.suppressed = false
    }

    private func beginCycle() {
        cycleIndex = cycleMemory.startIndex(in: store.clips)
        cycleCancelled = false
        let mods = cmdKey | shiftKey
        cycleKeys = [
            HotKey(keyCode: kVK_LeftArrow, modifiers: mods) { [weak self] in self?.step(-1) },
            HotKey(keyCode: kVK_RightArrow, modifiers: mods) { [weak self] in self?.step(1) },
            HotKey(keyCode: kVK_Delete, modifiers: mods) { [weak self] in self?.removeCurrent() },
            HotKey(keyCode: kVK_Escape, modifiers: mods) { [weak self] in self?.cancelCycle() },
        ].compactMap { $0 }

        let timer = Timer(timeInterval: 0.03, repeats: true) { [weak self] _ in
            let flags = NSEvent.modifierFlags
            if !flags.contains(.command) || !flags.contains(.shift) { self?.endCycle() }
        }
        RunLoop.main.add(timer, forMode: .common)
        modifierTimer = timer
    }

    private func step(_ delta: Int) {
        guard !cycleCancelled else { return }
        let n = store.clips.count
        guard n > 0 else { return }
        if cycleIndex + delta < 0 {
            Self.edgeSound?.stop()
            Self.edgeSound?.play()
            return
        }
        cycleIndex = (cycleIndex + delta) % n
        showCard(cycleIndex)
    }

    private static let edgeSound: NSSound? = {
        let sound = NSSound(named: "Tink")
        sound?.volume = 0.5
        return sound
    }()

    private func removeCurrent() {
        guard pressCount >= 1, store.clips.indices.contains(cycleIndex) else { return }
        store.delete(store.clips[cycleIndex].id)
        if store.clips.isEmpty { cancelCycle(); return }
        cycleIndex = min(cycleIndex, store.clips.count - 1)
        showCard(cycleIndex)
    }

    private func cancelCycle() {
        cycleCancelled = true
        hideCard()
    }

    private func endCycle() {
        modifierTimer?.invalidate()
        modifierTimer = nil
        cycleKeys.forEach { $0.unregister() }
        cycleKeys = []

        pressCount = 0
        hideCard()
        cycleMemory.ended(on: cycleIndex, clips: store.clips)
        guard !cycleCancelled, store.clips.indices.contains(cycleIndex) else { return }
        paster.paste(store.clips[cycleIndex], plain: false)
    }
}


// MARK: - Notch tab

private struct ClipboardOpenView: View {
    @ObservedObject var clipboard: ClipboardFeature
    static let rowHeight: CGFloat = 21
    /// One scrolling column, newest first; the rest are in the ⌃⌘V panel.
    static let shown = 50

    var body: some View {
        let all = clipboard.store.clips
        let clips = Array(all.prefix(Self.shown))
        if clips.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "doc.on.clipboard").font(.system(size: 22)).foregroundStyle(.primary.opacity(0.5))
                Text("Nothing copied yet").font(.system(size: 13, weight: .medium))
                Text("Copy something and it’ll show up here").font(.system(size: 11)).foregroundStyle(.primary.opacity(0.55))
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                if NotchModel.rendering {
                    // ImageRenderer can't draw a ScrollView: snapshots show the top of the list.
                    rows(Array(clips.prefix(6)))
                        .frame(maxHeight: .infinity, alignment: .top)
                        .clipped()
                } else {
                    ScrollView(.vertical) { rows(clips) }
                        .frame(maxHeight: .infinity)
                }
                HStack {
                    Text("Click to copy, then ⌘V  ·  Hover for the whole clip  ·  Hold ⌘⇧ and tap V to cycle")
                    Spacer()
                    Text("\(clips.count) of \(all.count)  ·")
                    Button("Search all  ⌃⌘V") { clipboard.togglePanel() }
                        .buttonStyle(.plain)
                        .foregroundStyle(.primary.opacity(0.8))
                }
                .font(.system(size: 11))
                .foregroundStyle(.primary.opacity(0.5))
            }
        }
    }

    private func rows(_ clips: [Clip]) -> some View {
        LazyVStack(spacing: 1) {
            ForEach(clips) { clip in ClipRow(clip: clip, clipboard: clipboard).frame(height: Self.rowHeight) }
        }
    }
}

/// One clip on one line: a type icon (or the picture / colour itself), the first line, and where and when it was copied.
/// Hover shows pin and delete in place of the source; the tooltip holds the whole clip.
private struct ClipRow: View {
    let clip: Clip
    @ObservedObject var clipboard: ClipboardFeature

    var body: some View {
        let hovering = clipboard.hovered == clip.id
        HStack(spacing: 8) {
            leading.frame(width: 16, height: 16)
            Text(clip.title.isEmpty ? clip.kind.label : clip.title)
                .font(clip.kind == .code || clip.kind == .color ? .system(size: 11, design: .monospaced) : .system(size: 12))
                .foregroundStyle(clip.kind == .link ? AnyShapeStyle(Color.notchAccent) : AnyShapeStyle(.primary.opacity(0.9)))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            if clipboard.justCopied == clip.id {
                Label("Copied · ⌘V to paste", systemImage: "checkmark")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color.notchAccent)
                    .labelStyle(.titleAndIcon)
                    .fixedSize()
            } else if hovering {
                HStack(spacing: 3) {
                    action(clip.pinned ? "pin.slash" : "pin", clip.pinned ? "Unpin" : "Pin") { clipboard.store.togglePin(clip.id) }
                    action("trash", "Delete") { clipboard.store.delete(clip.id) }
                }
            } else {
                HStack(spacing: 3) {
                    if clip.pinned { Image(systemName: "pin.fill").font(.system(size: 8)) }
                    Text("\(clip.sourceApp ?? "Unknown app") · \(clip.copiedAt.shortAge)")
                }
                .font(.system(size: 10.5))
                .foregroundStyle(.primary.opacity(0.5))
                .lineLimit(1)
                .fixedSize()
            }
        }
        .padding(.horizontal, 7)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(hovering ? 0.08 : 0)))
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { clipboard.hovered = clip.id } else if clipboard.hovered == clip.id { clipboard.hovered = nil }
        }
        .onTapGesture { clipboard.copyForPaste(clip) }
        .help(clip.kind == .image ? "\(clip.title) · click to copy" : String(clip.text.prefix(400)))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { clipboard.copyForPaste(clip) }
    }

    @ViewBuilder private var leading: some View {
        switch clip.kind {
        case .image:
            if let image = clipboard.store.thumbnail(for: clip) {
                Image(nsImage: image).resizable().scaledToFill()
                    .frame(width: 16, height: 16)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            } else {
                glyph
            }
        case .color:
            if let swatch = Color(cssHex: clip.text) {
                RoundedRectangle(cornerRadius: 4).fill(swatch)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.primary.opacity(0.15), lineWidth: 0.5))
            } else {
                glyph
            }
        default:
            glyph
        }
    }

    private var glyph: some View {
        Image(systemName: clip.kind.symbol)
            .font(.system(size: 8.5, weight: .semibold))
            .foregroundStyle(.primary.opacity(0.55))
            .frame(width: 16, height: 16)
            .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.07)))
    }

    private func action(_ symbol: String, _ label: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .semibold))
                .frame(width: 18, height: 18)
                .foregroundStyle(Color.white)
                .background(Circle().fill(Color.black.opacity(0.75)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

// MARK: - Settings page

final class AccessibilityState: ObservableObject {
    @Published var granted = AXIsProcessTrusted()
    func refresh() { granted = AXIsProcessTrusted() }
}

private struct ClipboardSettingsView: View {
    let clipboard: ClipboardFeature
    @ObservedObject var settings: ClipboardSettings
    @ObservedObject private var store: ClipStore
    @ObservedObject private var access = AccessibilityState()

    init(clipboard: ClipboardFeature, settings: ClipboardSettings) {
        self.clipboard = clipboard
        self.settings = settings
        store = clipboard.store
    }

    var body: some View {
        Form {
            Section("History") {
                Toggle("Record copies", isOn: $settings.capturing)
                Picker("Remember", selection: $settings.historyLimit) {
                    Text("50 clips").tag(50)
                    Text("200 clips").tag(200)
                    Text("1,000 clips").tag(1000)
                }
                Picker("Forget clips after", selection: $settings.forgetAfterDays) {
                    Text("1 day").tag(1)
                    Text("7 days").tag(7)
                    Text("30 days").tag(30)
                    Text("Never").tag(0)
                }
                Toggle("Keep images and screenshots", isOn: $settings.keepImages)
                Toggle("Move pasted clip to top", isOn: $settings.movePastedToTop)
                LabeledContent("\(store.clips.count) clips stored") {
                    Button("Clear History…") { clipboard.confirmClearHistory() }
                }
            }

            Section("Shortcuts") {
                LabeledContent("Open quick paste panel", value: "⌃⌘V")
                LabeledContent("Peek and cycle through clips", value: "Hold ⌘⇧, tap V")
                LabeledContent("Paste as plain text", value: "⌥↩ in the panel")
            }

            Section {
                Toggle("Skip passwords and concealed copies", isOn: $settings.skipConcealed)
                ForEach(settings.ignoredApps) { app in
                    HStack {
                        Text(app.name)
                        Spacer()
                        Button {
                            settings.ignoredApps.removeAll { $0.bundleID == app.bundleID }
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Stop ignoring \(app.name)")
                    }
                }
                Button("Add App to Ignore…", action: addIgnoredApp)
            } header: {
                Text("Privacy")
            } footer: {
                Text("Copies made in ignored apps are never recorded.")
                    .font(.callout).foregroundStyle(.secondary)
            }

            Section("Permissions") {
                LabeledContent("Accessibility") {
                    if access.granted {
                        Label("Granted", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("Open System Settings…") {
                            Paster.ensureAccessibility(prompt: true)
                            let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
                if !access.granted {
                    Text("Needed to paste for you. Without it, the clip is copied and you press ⌘V yourself.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            access.refresh()
        }
    }

    private func addIgnoredApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        panel.prompt = "Ignore"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
                  !settings.isIgnored(bundleID: id) else { continue }
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            settings.ignoredApps.append(IgnoredApp(bundleID: id, name: name))
        }
    }
}
