import Foundation

#if Updater && !UX_TESTING_APP
import Sparkle

final class SoftwareUpdateController {
    private let updaterController: SPUStandardUpdaterController?

    @MainActor
    init(startingUpdater: Bool = true) {
        guard Self.hasRequiredBundleConfiguration else {
            updaterController = nil
            return
        }

        updaterController = SPUStandardUpdaterController(
            startingUpdater: startingUpdater,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
    }

    @MainActor
    var isEnabled: Bool {
        updaterController != nil
    }

    @MainActor
    var canCheckForUpdates: Bool {
        updaterController?.updater.canCheckForUpdates ?? false
    }

    @MainActor
    var automaticallyChecksForUpdates: Bool {
        get {
            updaterController?.updater.automaticallyChecksForUpdates ?? false
        }
        set {
            updaterController?.updater.automaticallyChecksForUpdates = newValue
        }
    }

    @MainActor
    var lastUpdateCheckDate: Date? {
        updaterController?.updater.lastUpdateCheckDate
    }

    @MainActor
    func checkForUpdates() {
        updaterController?.checkForUpdates(nil)
    }

    private static var hasRequiredBundleConfiguration: Bool {
        guard
            let feedURL = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String,
            let publicKey = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String
        else {
            return false
        }

        return !feedURL.isEmpty && !publicKey.isEmpty
    }
}
#else
@MainActor
final class SoftwareUpdateController {
    init(startingUpdater: Bool = true) {}
    let isEnabled = false
    let canCheckForUpdates = false
    let lastUpdateCheckDate: Date? = nil
    var automaticallyChecksForUpdates: Bool {
        get { false }
        set {}
    }
    func checkForUpdates() {}
}
#endif
