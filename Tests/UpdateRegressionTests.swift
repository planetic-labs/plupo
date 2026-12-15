import Foundation

@main
struct UpdateRegressionTests {
    static func main() {
        precondition(UpdateChecker.displayVersion("0.2.0", build: "0.2.0b1") == "0.2.0b1")
        precondition(UpdateChecker.displayVersion("0.2.0-beta.12", build: "0.2.0b12") == "0.2.0b12")
        precondition(UpdateChecker.displayVersion("0.2.0", build: "0.2.0") == "0.2.0")
        precondition(UpdateChecker.displayVersion("0.2.0", build: "42") == "0.2.0")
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
