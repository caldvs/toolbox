import Foundation

struct IgnoredApp: Codable, Hashable, Identifiable {
    var bundleID: String
    var name: String
    var id: String { bundleID }
}

/// User preferences, persisted in UserDefaults.
final class ClipboardSettings: ObservableObject {
    private let defaults: UserDefaults

    @Published var capturing: Bool { didSet { defaults.set(capturing, forKey: "capturing") } }
    @Published var historyLimit: Int { didSet { defaults.set(historyLimit, forKey: "historyLimit") } }
    /// 0 means never forget.
    @Published var forgetAfterDays: Int { didSet { defaults.set(forgetAfterDays, forKey: "forgetAfterDays") } }
    @Published var keepImages: Bool { didSet { defaults.set(keepImages, forKey: "keepImages") } }
    @Published var movePastedToTop: Bool { didSet { defaults.set(movePastedToTop, forKey: "movePastedToTop") } }
    @Published var skipConcealed: Bool { didSet { defaults.set(skipConcealed, forKey: "skipConcealed") } }
    @Published var ignoredApps: [IgnoredApp] {
        didSet { defaults.set(try? JSONEncoder().encode(ignoredApps), forKey: "ignoredApps") }
    }

    static let defaultIgnored = [
        IgnoredApp(bundleID: "com.1password.1password", name: "1Password"),
        IgnoredApp(bundleID: "com.agilebits.onepassword7", name: "1Password 7"),
        IgnoredApp(bundleID: "com.apple.keychainaccess", name: "Keychain Access"),
        IgnoredApp(bundleID: "com.apple.Passwords", name: "Passwords"),
    ]

    /// Keys the standalone Stash app used; copied across once so its settings carry over.
    private static let carriedKeys = ["capturing", "historyLimit", "forgetAfterDays", "keepImages",
                                      "movePastedToTop", "skipConcealed", "ignoredApps"]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if defaults == .standard, !defaults.bool(forKey: "clipboardSettingsImported") {
            if let old = UserDefaults(suiteName: "app.stash.mac") {
                for key in Self.carriedKeys {
                    if let value = old.object(forKey: key) { defaults.set(value, forKey: key) }
                }
            }
            defaults.set(true, forKey: "clipboardSettingsImported")
        }
        defaults.register(defaults: [
            "capturing": true,
            "historyLimit": 200,
            "forgetAfterDays": 30,
            "keepImages": true,
            "movePastedToTop": false,
            "skipConcealed": true,
        ])
        capturing = defaults.bool(forKey: "capturing")
        historyLimit = defaults.integer(forKey: "historyLimit")
        forgetAfterDays = defaults.integer(forKey: "forgetAfterDays")
        keepImages = defaults.bool(forKey: "keepImages")
        movePastedToTop = defaults.bool(forKey: "movePastedToTop")
        skipConcealed = defaults.bool(forKey: "skipConcealed")
        if let data = defaults.data(forKey: "ignoredApps"),
           let apps = try? JSONDecoder().decode([IgnoredApp].self, from: data) {
            ignoredApps = apps
        } else {
            ignoredApps = ClipboardSettings.defaultIgnored
        }
    }

    func isIgnored(bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return ignoredApps.contains { $0.bundleID == bundleID }
    }
}
