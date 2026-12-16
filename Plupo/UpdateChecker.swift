import Foundation
import Combine
#if !PLUPO_STANDALONE_TESTS
import Sparkle
#endif

@MainActor
final class UpdateChecker: ObservableObject {
    enum Schedule: String {
        case launch, daily, weekly, manual

        var interval: TimeInterval? {
            switch self {
            case .daily: 86_400
            case .weekly: 604_800
            case .launch, .manual: nil
            }
        }
    }

    enum Request: Equatable {
        case schedule(TimeInterval?)
        case launch, manual
    }

    #if PLUPO_STANDALONE_TESTS
    static let shared = UpdateChecker { _ in }
    #else
    static let shared = UpdateChecker { request in
        switch request {
        case .schedule(let interval):
            let updater = controller.updater
            if let interval, updater.updateCheckInterval != interval {
                updater.updateCheckInterval = interval
            }
            if updater.automaticallyChecksForUpdates != (interval != nil) {
                updater.automaticallyChecksForUpdates = interval != nil
            }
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

    // Configure the native scheduler before its first run-loop cycle.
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
    private static let scheduleKey = "updateCheckSchedule"
    @Published var schedule: Schedule {
        didSet {
            guard schedule != oldValue else { return }
            defaults.set(schedule.rawValue, forKey: Self.scheduleKey)
            if didStart { perform(.schedule(schedule.interval)) }
        }
    }

    init(defaults: UserDefaults = .standard, perform: @escaping (Request) -> Void) {
        self.defaults = defaults
        self.perform = perform
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        installedVersion = version.map { Self.displayVersion($0, build: build) }
        previewEnabled = defaults.object(forKey: Self.previewKey) as? Bool ?? build.contains("b")
        let previouslyDisabled = defaults.object(forKey: Self.launchKey) as? Bool == false
        schedule = defaults.string(forKey: Self.scheduleKey).flatMap(Schedule.init(rawValue:))
            ?? (previouslyDisabled ? .manual : .daily)
    }

    func start() {
        guard !didStart else { return }
        didStart = true
        perform(.schedule(schedule.interval))
        if schedule != .manual { perform(.launch) }
    }

    func check() { perform(.manual) }
}
