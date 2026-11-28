import SwiftUI

/// A one-off moment that briefly takes over the closed notch (a new screenshot, a timer ending).
/// `left` sits left of the notch, `right` sits right of it.
struct NotchEvent: Identifiable {
    let id = UUID()
    let left: AnyView
    let right: AnyView
    var duration: TimeInterval = 3
}

/// The contract every feature plugs into. Subclass it, override what you need,
/// and add an instance to the list in AppDelegate.
///
/// - Tab: `name`, `symbol` (an SF Symbol) and `tint`.
/// - Open view: `content()`, shown inside the open notch, `contentHeight` points tall.
/// - Live wing (optional): return true from `isLive`, then `compact()` and `splitWing()`.
/// - Event (optional): call `host?.post(...)`.
/// - Drops (optional): `acceptsDrops` + `handleDrop`.
/// - Settings (optional): `settingsView()`.
class Feature: ObservableObject, Identifiable {
    let id: String
    let name: String
    let symbol: String
    let tint: Color
    let summary: String
    weak var host: NotchModel?

    init(id: String, name: String, symbol: String, tint: Color, summary: String) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.tint = tint
        self.summary = summary
    }

    /// The tab's label in the open notch; shorter than `name` where space is tight.
    var tabName: String { name }
    /// True when the feature has something to show in the closed notch.
    var isLive: Bool { false }
    /// How the feature behaves in the closed notch, in words, for Settings.
    var closedBehaviour: String { "Hidden when closed" }
    var acceptsDrops: Bool { false }
    /// Height of the open view. Most tabs use the shared default; a tab that lists more can ask for more.
    var contentHeight: CGFloat { NotchModel.contentHeight }

    func start() {}
    /// Called once after `start()` and whenever the feature is switched on or off in Settings.
    /// Features that watch things or own global shortcuts should stop them when off.
    func enabledDidChange(_ on: Bool) {}
    func content() -> AnyView { AnyView(EmptyView()) }
    /// Its status squeezed into one side of the notch (used when two features are live).
    func compact() -> AnyView { AnyView(EmptyView()) }
    /// Its status split across both sides (used when it is the only live feature).
    func splitWing() -> (left: AnyView, right: AnyView) { (compact(), AnyView(EmptyView())) }
    func handleDrop(_ providers: [NSItemProvider]) -> Bool { false }
    func settingsView() -> AnyView? { nil }
}

extension Color {
    static let notchAccent = Color(red: 0.184, green: 0.435, blue: 0.871)
    /// The notch's background: black in dark mode (it blends with the hardware notch), near-white in light.
    static let notchSurface = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .black : NSColor(white: 0.985, alpha: 1)
    })
}

extension Date {
    var ageText: String {
        let s = Int(Date().timeIntervalSince(self))
        if s < 60 { return "Just now" }
        if s < 3600 { return "\(s / 60) min ago" }
        return "\(s / 3600) h ago"
    }
}
