import Combine
import Foundation

/// Holds every feature, their order and which are switched on.
/// Re-publishes any change inside a feature, so the notch redraws when a feature does.
final class FeatureRegistry: ObservableObject {
    let all: [Feature]
    let settings: AppSettings
    private var bag = Set<AnyCancellable>()

    init(features: [Feature], settings: AppSettings) {
        all = features
        self.settings = settings
        for feature in features {
            feature.objectWillChange
                .sink { [weak self] _ in self?.objectWillChange.send() }
                .store(in: &bag)
        }
        settings.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &bag)
    }

    /// All features in the user's order; ones not in the saved order go at the end.
    var ordered: [Feature] {
        let order = settings.featureOrder
        return all.sorted { a, b in
            (order.firstIndex(of: a.id) ?? Int.max, all.firstIndex { $0 === a }!)
                < (order.firstIndex(of: b.id) ?? Int.max, all.firstIndex { $0 === b }!)
        }
    }

    var active: [Feature] { ordered.filter(isEnabled) }

    func isEnabled(_ feature: Feature) -> Bool { !settings.disabledFeatures.contains(feature.id) }

    func setEnabled(_ feature: Feature, _ on: Bool) {
        var disabled = settings.disabledFeatures.filter { $0 != feature.id }
        if !on { disabled.append(feature.id) }
        settings.disabledFeatures = disabled
        feature.enabledDidChange(on)
    }

    func move(from source: IndexSet, to destination: Int) {
        var ids = ordered.map(\.id)
        ids.move(fromOffsets: source, toOffset: destination)
        settings.featureOrder = ids
    }
}
