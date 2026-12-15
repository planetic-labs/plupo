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

    private final class Delegate: NSObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate, SUVersionDisplay {
        nonisolated func standardUserDriverRequestsVersionDisplayer() -> (any SUVersionDisplay)? { self }

        nonisolated func formatBundleDisplayVersion(_ display: String, withBundleVersion build: String,
                                                     matchingUpdate: SUAppcastItem?) -> String {
            UpdateChecker.displayVersion(display, build: build)
        }

        nonisolated func formatUpdateVersion(fromUpdate update: SUAppcastItem,
                                             andBundleDisplayVersion display: AutoreleasingUnsafeMutablePointer<NSString>,
                                             withBundleVersion build: String) -> String {
            display.pointee = UpdateChecker.displayVersion(display.pointee as String, build: build) as NSString
            return UpdateChecker.displayVersion(update.displayVersionString, build: update.versionString)
        }

        func allowedChannels(for updater: SPUUpdater) -> Set<String> {
            UpdateChecker.shared.previewEnabled ? ["preview"] : []
        }
    }

    private static let delegate = Delegate()

    // Start Sparkle only on the first permitted check. Its periodic scheduler is off.
    private static let controller = SPUStandardUpdaterController(
        startingUpdater: true, updaterDelegate: delegate, userDriverDelegate: delegate
    )
    #endif

    nonisolated static func displayVersion(_ display: String, build: String) -> String {
        build.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+b[1-9][0-9]*$"#, options: .regularExpression) == nil ? display : build
    }

    let installedVersion: String?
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
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        installedVersion = version.map { Self.displayVersion($0, build: build) }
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
