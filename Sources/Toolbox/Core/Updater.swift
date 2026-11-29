import Combine
import Foundation
import Sparkle

/// Sparkle auto-updates. The feed (`SUFeedURL`) and the public signing key (`SUPublicEDKey`) are in
/// Info.plist; `scripts/release.sh` builds, signs and publishes each version and its appcast entry.
final class Updater: ObservableObject {
    static let shared = Updater()

    /// Nil when not running from a built Toolbox.app (`swift run`, `--snapshot`, `--selftest`).
    private let controller: SPUStandardUpdaterController?
    private var bag = Set<AnyCancellable>()

    @Published private(set) var canCheck = false
    @Published var checksAutomatically: Bool {
        didSet { controller?.updater.automaticallyChecksForUpdates = checksAutomatically }
    }

    var isAvailable: Bool { controller != nil }

    private init() {
        let inApp = Bundle.main.bundleURL.pathExtension == "app"
            && Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil
        controller = inApp ? SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil) : nil
        checksAutomatically = controller?.updater.automaticallyChecksForUpdates ?? false
        controller?.updater.publisher(for: \.canCheckForUpdates)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.canCheck = $0 }
            .store(in: &bag)
    }

    var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    @objc func checkForUpdates() {
        controller?.checkForUpdates(nil)
    }
}
