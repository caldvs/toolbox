import Foundation

enum DisplayMode: String, CaseIterable, Identifiable {
    case builtIn, mouse
    var id: String { rawValue }
    var label: String {
        switch self {
        case .builtIn: return "Built-in display"
        case .mouse: return "Display with the mouse"
        }
    }
}

enum NotchAppearance: String, CaseIterable, Identifiable {
    case dark, light, frosted, system
    var id: String { rawValue }
    var label: String {
        switch self {
        case .dark: return "Dark"
        case .light: return "Light"
        case .frosted: return "Frosted"
        case .system: return "Match macOS"
        }
    }
}

/// UserDefaults-backed preferences. Views bind to these directly.
final class AppSettings: ObservableObject {
    private let defaults: UserDefaults

    private enum Key {
        static let openOnHover = "openOnHover"
        static let displayMode = "displayMode"
        static let appearance = "notchAppearance"
        static let featureOrder = "featureOrder"
        static let disabledFeatures = "disabledFeatures"
        static let stashMinutes = "stashMinutes"
        static let keepDesktopClean = "keepDesktopClean"
        static let focusMinutes = "focusMinutes"
        static let breakMinutes = "breakMinutes"
    }

    @Published var openOnHover: Bool { didSet { defaults.set(openOnHover, forKey: Key.openOnHover) } }
    @Published var displayMode: DisplayMode { didSet { defaults.set(displayMode.rawValue, forKey: Key.displayMode) } }
    @Published var appearance: NotchAppearance { didSet { defaults.set(appearance.rawValue, forKey: Key.appearance) } }
    /// Feature ids, front to back. Sets the tab order and who gets the closed notch first.
    @Published var featureOrder: [String] { didSet { defaults.set(featureOrder, forKey: Key.featureOrder) } }
    @Published var disabledFeatures: [String] { didSet { defaults.set(disabledFeatures, forKey: Key.disabledFeatures) } }

    // Stash
    @Published var stashMinutes: Int { didSet { defaults.set(stashMinutes, forKey: Key.stashMinutes) } }
    @Published var keepDesktopClean: Bool { didSet { defaults.set(keepDesktopClean, forKey: Key.keepDesktopClean) } }

    // Timer
    @Published var focusMinutes: Int { didSet { defaults.set(focusMinutes, forKey: Key.focusMinutes) } }
    @Published var breakMinutes: Int { didSet { defaults.set(breakMinutes, forKey: Key.breakMinutes) } }

    /// Whether the notch should be drawn light right now.
    var notchIsLight: Bool {
        switch appearance {
        case .dark: return false
        case .light, .frosted: return true
        case .system: return UserDefaults.standard.string(forKey: "AppleInterfaceStyle") != "Dark"
        }
    }

    /// `defaults`: the self-tests pass a throwaway suite so they never touch real settings.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Key.openOnHover: true,
            Key.displayMode: DisplayMode.builtIn.rawValue,
            Key.stashMinutes: 60,
            Key.keepDesktopClean: false,
            Key.focusMinutes: 25,
            Key.breakMinutes: 5,
        ])
        openOnHover = defaults.bool(forKey: Key.openOnHover)
        displayMode = DisplayMode(rawValue: defaults.string(forKey: Key.displayMode) ?? "") ?? .builtIn
        appearance = NotchAppearance(rawValue: defaults.string(forKey: Key.appearance) ?? "") ?? .dark
        featureOrder = defaults.stringArray(forKey: Key.featureOrder) ?? []
        disabledFeatures = defaults.stringArray(forKey: Key.disabledFeatures) ?? []
        stashMinutes = defaults.integer(forKey: Key.stashMinutes)
        keepDesktopClean = defaults.bool(forKey: Key.keepDesktopClean)
        focusMinutes = defaults.integer(forKey: Key.focusMinutes)
        breakMinutes = defaults.integer(forKey: Key.breakMinutes)
    }
}
