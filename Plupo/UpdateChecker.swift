import Foundation
import Combine
#if !PLUPO_STANDALONE_TESTS
import Sparkle
#endif

@MainActor
final class UpdateChecker: ObservableObject {
    enum Request { case launch, manual }

    #if PLUPO_STANDALONE_TESTS
    static let shared = UpdateChecker { _ in }
    #else
    static let shared = UpdateChecker { request in
        switch request {
        case .launch: controller.updater.checkForUpdatesInBackground()
        case .manual: controller.checkForUpdates(nil)
        }
    }

    private final class Channels: NSObject, SPUUpdaterDelegate {
        func allowedChannels(for updater: SPUUpdater) -> Set<String> {
            UpdateChecker.shared.previewEnabled ? ["preview"] : []
        }
    }

    private static let channels = Channels()

    // Start Sparkle only on the first permitted check. Its periodic scheduler is off.
    private static let controller = SPUStandardUpdaterController(
        startingUpdater: true, updaterDelegate: channels, userDriverDelegate: nil
    )
    #endif

    private let defaults: UserDefaults
    private let perform: (Request) -> Void
    private static let launchKey = "automaticallyChecksForUpdates"
    private static let previewKey = "includePreviewUpdates"
    @Published var previewEnabled: Bool {
        didSet { defaults.set(previewEnabled, forKey: Self.previewKey) }
    }
    private var didStart = false
    @Published var automaticallyChecks: Bool {
        didSet { defaults.set(automaticallyChecks, forKey: Self.launchKey) }
    }

    init(defaults: UserDefaults = .standard, perform: @escaping (Request) -> Void) {
        self.defaults = defaults
        self.perform = perform
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        previewEnabled = defaults.object(forKey: Self.previewKey) as? Bool ?? build.contains("b")
        automaticallyChecks = defaults.object(forKey: Self.launchKey) as? Bool ?? true
    }

    func start() {
        guard !didStart else { return }
        didStart = true
        if automaticallyChecks { perform(.launch) }
    }

    func check() { perform(.manual) }
}
