import Foundation
#if canImport(Sparkle)
import Sparkle
#endif

@MainActor
final class ExperimentalUpdateInstaller {
    static let shared = ExperimentalUpdateInstaller()
    static let enabledKey = "experimentalFeaturesEnabled"

    #if canImport(Sparkle)
    private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil
    )
    #endif

    private init() {}

    var isConfigured: Bool {
        guard let feed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String,
              let url = URL(string: feed), ["http", "https"].contains(url.scheme ?? ""),
              let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
              Data(base64Encoded: key)?.count == 32 else { return false }
        return true
    }

    func check() {
        #if canImport(Sparkle)
        guard isConfigured, UserDefaults.standard.bool(forKey: Self.enabledKey) else { return }
        controller.checkForUpdates(nil)
        #endif
    }
}
