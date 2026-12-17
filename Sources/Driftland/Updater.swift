import Combine
import Foundation
import Sparkle

/// Automatic updates via Sparkle. The feed URL and public key are written into Info.plist
/// by scripts/release.sh; local development builds have no feed, so updates stay off.
@Observable
final class Updater {
    static let shared = Updater()

    /// True when this build knows where to look for updates.
    let isAvailable: Bool
    private(set) var canCheck = false

    @ObservationIgnored private let controller: SPUStandardUpdaterController?
    @ObservationIgnored private var subscriptions = Set<AnyCancellable>()

    var automaticallyChecks: Bool {
        get { access(keyPath: \.automaticallyChecks); return controller?.updater.automaticallyChecksForUpdates ?? false }
        set {
            withMutation(keyPath: \.automaticallyChecks) {
                controller?.updater.automaticallyChecksForUpdates = newValue
            }
        }
    }

    private init() {
        let info = Bundle.main.infoDictionary ?? [:]
        let feed = info["SUFeedURL"] as? String ?? ""
        let key = info["SUPublicEDKey"] as? String ?? ""
        isAvailable = !feed.isEmpty && !key.isEmpty
        controller = isAvailable
            ? SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
            : nil
        controller?.updater.publisher(for: \.canCheckForUpdates)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.canCheck = $0 }
            .store(in: &subscriptions)
    }

    func checkForUpdates() {
        controller?.checkForUpdates(nil)
    }

    var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let v = info["CFBundleShortVersionString"] as? String ?? "dev"
        let b = info["CFBundleVersion"] as? String ?? ""
        return b.isEmpty || b == v ? v : "\(v) (\(b))"
    }
}
