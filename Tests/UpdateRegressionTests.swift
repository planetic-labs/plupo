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
        precondition(fresh.schedule == .daily)
        fresh.start()
        fresh.start()
        precondition(requests == [.schedule(86_400), .launch])

        defaults.set(false, forKey: "automaticallyChecksForUpdates")
        let upgraded = makeChecker()
        requests.removeAll()
        upgraded.start()
        upgraded.check()
        precondition(requests == [.schedule(nil), .manual])

        for (mode, interval) in [(UpdateChecker.Schedule.weekly, 604_800.0 as Double?),
                                 (.launch, nil), (.daily, 86_400), (.manual, nil)] {
            requests.removeAll()
            upgraded.schedule = mode
            precondition(requests == [.schedule(interval)])
            let restarted = makeChecker()
            precondition(restarted.schedule == mode)
            requests.removeAll()
            restarted.start()
            precondition(requests == (mode == .manual ? [.schedule(nil)] : [.schedule(interval), .launch]))
        }
        print("Passed update schedule, launch, manual check and migration checks")
    }
}
