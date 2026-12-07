import Foundation

@main
struct UpdateRegressionTests {
    static func main() throws {
        precondition(ReleaseVersion("v0.1.10")! > ReleaseVersion("0.1.9")!)
        precondition(ReleaseVersion("1.0") == ReleaseVersion("1.0.0"))
        for invalid in ["", "v", "1..0", "1.0.0-beta", "-1.0.0", "1.2.3.4"] {
            precondition(ReleaseVersion(invalid) == nil)
        }
        func expect(_ condition: Bool) { precondition(condition) }
        func release(_ tag: String = "v0.2.0", draft: Bool = false, prerelease: Bool = false, asset: String = "Plupo-universal.dmg") throws -> PublishedRelease {
            let data = try JSONSerialization.data(withJSONObject: [
                "tag_name": tag, "draft": draft, "prerelease": prerelease, "assets": [["name": asset]]
            ])
            return try JSONDecoder().decode(PublishedRelease.self, from: data)
        }
        let download = URL(string: "https://github.com/planetic-labs/plupo/releases/download/v0.2.0/Plupo-universal.dmg")!
        let notes = URL(string: "https://github.com/planetic-labs/plupo/releases/tag/v0.2.0")!
        try expect(release().availability(for: "0.1.9", architecture: .intel) == .update(download: download, notes: notes))
        try expect(release().availability(for: "0.2.0", architecture: .arm64) == .current)
        try expect(release(draft: true).availability(for: "0.1.0", architecture: .arm64) == .invalidRelease)
        try expect(release(prerelease: true).availability(for: "0.1.0", architecture: .arm64) == .invalidRelease)
        let armOnly = try release(asset: "Plupo-arm64.dmg")
        expect(armOnly.availability(for: "0.1.0", architecture: .intel) == .incompatible)
        expect(armOnly.availability(for: "0.1.0", architecture: .arm64)
               == .update(download: download.deletingLastPathComponent().appendingPathComponent("Plupo-arm64.dmg"), notes: notes))
        try expect(release(asset: "source.zip").availability(for: "0.1.0", architecture: .arm64) == .incompatible)
        try expect(release("v0.2.0-beta").availability(for: "0.1.0", architecture: .arm64) == .invalidRelease)
        print("Passed update version and release eligibility checks")
    }
}
