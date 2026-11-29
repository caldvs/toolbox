import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = AppSettings()
    private var registry: FeatureRegistry!
    private var model: NotchModel!
    private var notch: NotchController!
    private var settingsWindow: SettingsWindowController!
    private var statusItem: NSStatusItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Before any feature loads its data: move it out of the old Murmur / Stash / Notchkit folders.
        for line in DataFolders.migrate() { NSLog("Toolbox data: %@", line) }
        // Every feature is listed here. Adding one = write a Feature subclass and add it to this array.
        let features: [Feature] = [
            ScreenshotsFeature(settings: settings),
            ClipboardFeature(),
            MurmurFeature(),
            CalendarFeature(),
            TimerFeature(settings: settings),
            ShelfFeature(),
            SunFeature(),
            WorkFeature(),
        ]
        registry = FeatureRegistry(features: features, settings: settings)
        model = NotchModel(registry: registry)
        settingsWindow = SettingsWindowController(settings: settings, registry: registry)
        model.onOpenSettings = { [weak self] page in
            // Close the notch (even when pinned) so it isn't left covering the Settings window.
            self?.model.close()
            self?.settingsWindow.show(page: page)
        }

        for feature in features {
            feature.host = model
            feature.start()
            feature.enabledDidChange(registry.isEnabled(feature))
        }

        notch = NotchController(model: model, settings: settings)
        // `--settings [page]` opens Settings at launch (handy for checking its layout).
        if let i = CommandLine.arguments.firstIndex(of: "--settings") {
            let page = CommandLine.arguments.count > i + 1 ? CommandLine.arguments[i + 1] : nil
            settingsWindow.show(page: page)
        }
        // `--open [tab]` opens the notch pinned on a tab (for checking the real look on screen).
        if let i = CommandLine.arguments.firstIndex(of: "--open") {
            let tab = CommandLine.arguments.count > i + 1 ? CommandLine.arguments[i + 1] : nil
            model.pinned = true
            model.open(selecting: tab)
        }
        setUpStatusItem()
        _ = Updater.shared  // starts Sparkle's scheduled update checks
        // `--check-updates` runs a user-initiated check at launch (for testing a release).
        if CommandLine.arguments.contains("--check-updates") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { Updater.shared.checkForUpdates() }
        }
    }

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let image = NSImage(systemSymbolName: "rectangle.topthird.inset.filled", accessibilityDescription: "Toolbox")
        image?.isTemplate = true
        statusItem.button?.image = image

        let menu = NSMenu()
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        if Updater.shared.isAvailable {
            let updates = NSMenuItem(title: "Check for Updates…", action: #selector(Updater.checkForUpdates), keyEquivalent: "")
            updates.target = Updater.shared
            menu.addItem(updates)
        }
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Toolbox", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
    }

    @objc private func openSettings() { settingsWindow.show() }
}
