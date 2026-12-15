import Foundation

@main
struct UpdateRegressionTests {
    static func main() {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var requests: [UpdateChecker.Request] = []
        func makeChecker() -> UpdateChecker {
            UpdateChecker(defaults: defaults) { requests.append($0) }
        }
        let fresh = makeChecker()
        precondition(!fresh.previewEnabled)
        fresh.previewEnabled = true
        precondition(makeChecker().previewEnabled)
        fresh.previewEnabled = false
        precondition(!makeChecker().previewEnabled)
        fresh.start()
        fresh.start()
        precondition(requests == [.launch])

        defaults.set(false, forKey: "automaticallyChecksForUpdates")
        let upgraded = makeChecker()
        upgraded.start()
        precondition(requests == [.launch])
        upgraded.check()
        precondition(requests == [.launch, .manual])
        upgraded.automaticallyChecks = true
        makeChecker().start()
        precondition(requests == [.launch, .manual, .launch])
        print("Passed Sparkle request routing and preference migration checks")
    }
}
