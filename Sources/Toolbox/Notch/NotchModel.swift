import Combine
import SwiftUI

/// State of the notch: closed, showing an event, or open on a tab.
final class NotchModel: ObservableObject {
    static let openWidth: CGFloat = 700
    /// Every tab's content is this tall, so the open notch never changes size between tabs.
    static let contentHeight: CGFloat = 170
    /// Open notch spacing: under the tab row, below the content, and either side of it (from the visible edge, inside the top flare).
    static let tabGap: CGFloat = 16
    static let bottomMargin: CGFloat = 22
    static let sideInset: CGFloat = 24
    static let wingWidth: CGFloat = 78
    static let eventWingWidth: CGFloat = 190
    /// True while `--snapshot` renders views offscreen.
    static var rendering = false

    @Published var isOpen = false
    @Published var pinned = false
    @Published var selectedID: String?
    @Published private(set) var event: NotchEvent?
    @Published var notchSize = CGSize(width: 185, height: 32)
    @Published var hasNotch = true
    /// Hides the notch shape while another notch card (the clipboard's ⌘⇧V card) is showing.
    @Published var suppressed = false
    /// Light mode for the notch (Settings → General → Appearance).
    @Published var isLight = false
    /// Frosted: light, drawn in the menu bar's frosted material instead of white.
    @Published var isFrosted = false

    let registry: FeatureRegistry
    var onOpenSettings: (_ page: String?) -> Void = { _ in }

    private var bag = Set<AnyCancellable>()
    private var eventWork: DispatchWorkItem?

    init(registry: FeatureRegistry) {
        self.registry = registry
        registry.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &bag)
    }

    /// Up to two live features, highest priority first. The first gets the left wing.
    var live: [Feature] { Array(registry.active.filter(\.isLive).prefix(2)) }

    var currentTab: Feature? {
        let active = registry.active
        return active.first { $0.id == selectedID } ?? active.first
    }

    enum Look: Equatable { case idle, wings, event, open }

    var look: Look {
        if isOpen { return .open }
        if event != nil { return .event }
        if !live.isEmpty { return .wings }
        return .idle
    }

    /// Size of the black shape for the current look, in points.
    var shapeSize: CGSize {
        let n = notchSize
        switch look {
        case .open:
            return CGSize(width: Self.openWidth,
                          height: n.height + Self.tabGap + Self.contentHeight + Self.bottomMargin)
        case .event: return CGSize(width: n.width + Self.eventWingWidth * 2, height: n.height + 12)
        case .wings: return CGSize(width: n.width + Self.wingWidth * 2, height: n.height)
        case .idle: return n
        }
    }

    func open(selecting id: String? = nil) {
        if let id { selectedID = id }
        isOpen = true
    }

    func close() {
        isOpen = false
        pinned = false
    }

    func post(_ event: NotchEvent) {
        DispatchQueue.main.async { [self] in
            eventWork?.cancel()
            self.event = event
            let work = DispatchWorkItem { [weak self] in
                if self?.event?.id == event.id { self?.event = nil }
            }
            eventWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + event.duration, execute: work)
        }
    }
}
