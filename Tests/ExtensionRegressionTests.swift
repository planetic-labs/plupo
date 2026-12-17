import CryptoKit
import AppKit

@main
struct ExtensionRegressionTests {
    @MainActor static func main() async throws {
        let suite = "Plupo.ExtensionRegression.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var checks = 0
        func expect(_ value: @autoclosure () -> Bool, _ message: String) {
            checks += 1
            guard value() else { fatalError(message) }
        }
        do {
            let files = FileManager.default
            let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let folder = root.appendingPathComponent("installed")
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? files.removeItem(at: root) }
            let access = ExtensionInstallAccess(directory: folder, defaults: defaults, access: .unscoped)
            let keyName = ExtensionInstallAccess.key
            var prompts = 0
            func choose() -> URL? { prompts += 1; return folder }
            let cancelled = try access.perform(choose: { nil }) { _ in fatalError("Cancelled") }
            expect(!cancelled && defaults.data(forKey: keyName) == nil, "Cancellation grants nothing")
            _ = try access.perform(choose: choose) { _ in }
            expect(prompts == 1 && defaults.data(forKey: keyName) != nil, "Remember a confirmed folder")
            let reopened = ExtensionInstallAccess(directory: folder, defaults: defaults, access: .unscoped)
            _ = try reopened.perform(choose: choose) { _ in }
            expect(prompts == 1, "Reuse a resolved bookmark")
            var attempts = 0
            _ = try reopened.perform(choose: choose) { _ in
                attempts += 1
                if attempts == 1 { throw CocoaError(.fileWriteNoPermission) }
            }
            expect(prompts == 2 && attempts == 2, "Ask again once after a permission failure")
            do {
                _ = try reopened.perform(choose: choose) { _ in throw CocoaError(.fileWriteFileExists) }
                fatalError("Do not swallow unrelated errors")
            } catch let error as CocoaError where error.code == .fileWriteFileExists {}
            expect(prompts == 2, "Conflicts do not require permission")
            defaults.set(try FileBookmarkAccess.unscoped.bookmark(for: root), forKey: keyName)
            _ = try reopened.perform(choose: choose) { url in expect(url == folder, "Never write to a different directory") }
            expect(prompts == 3, "Reject a bookmark for the wrong folder")
            defaults.set(Data([0]), forKey: keyName)
            _ = try reopened.perform(choose: { nil }) { _ in fatalError("Revoked access") }
            expect(defaults.data(forKey: keyName) == nil, "Discard invalid grants")
            let script = root.appendingPathComponent("Test Action.sh")
            try Data("#!/bin/sh\nprintf %s \"$1\"\n".utf8).write(to: script)
            expect(!ShelfUserAction.isAction(script, in: root), "Non-executable scripts must be rejected")
            try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
            let workflow = root.appendingPathComponent("Old.workflow")
            try files.createDirectory(at: workflow, withIntermediateDirectories: false)
            for legacy in [script, workflow] {
                expect(!ShelfUserAction.isAction(legacy, in: root), "Reject standalone actions")
                do {
                    try ShelfUserAction.install(legacy, in: folder)
                    fatalError("Do not install standalone actions")
                } catch {}
                expect(files.fileExists(atPath: legacy.path), "Leave legacy files intact")
            }
            let key = Curve25519.Signing.PrivateKey()
            let data = Data("""
            {"catalogVersion":1,"extensions":[{"apiVersion":1,"id":"org.plupo.names","version":"1.10.0",
            "downloadURL":"https://planetic-labs.github.io/plupo-extensions/org.plupo.names-1.10.0.zip",
            "name":"File Names","description":"Test","author":"Test","icon":"doc","entrypoint":"main.py","sha256":"bad"}]}
            """.utf8)
            let signed = try key.signature(for: data) + data
            let publicKey = key.publicKey.rawRepresentation
            let index = try ExtensionCatalog.verify(signed, publicKey: publicKey)
            expect(index.count == 1 && index[0].newer(than: "1.9.9") && !index[0].newer(than: "2.0.0"), "Compare numeric versions")
            let latest = index[0]
            let previous = ExtensionCatalog.Entry(id: latest.id, name: latest.name, description: latest.description,
                author: latest.author, version: "1.9.9", icon: latest.icon, entrypoint: latest.entrypoint,
                sha256: "old", apiVersion: 1, downloadURL: root.appendingPathComponent("old.zip"))
            var attemptsByVersion: [String] = []
            var refreshCount = 0
            let (resolved, _) = try await ExtensionCatalog.downloadCurrent(previous, load: { item in
                attemptsByVersion.append(item.version)
                if item.id != latest.id || item.version != latest.version { throw ExtensionCatalog.Failure.missing }
                return root
            }, refreshCatalog: { index }, onRefresh: { _ in refreshCount += 1 })
            expect(resolved.version == latest.version && attemptsByVersion == ["1.9.9", "1.10.0"] && refreshCount == 1,
                   "Refresh stale catalog once and use the newer signed entry")
            for entries in [[], [previous], index] {
                var attempts = 0
                do {
                    _ = try await ExtensionCatalog.downloadCurrent(previous, load: { _ in
                        attempts += 1
                        throw ExtensionCatalog.Failure.missing
                    }, refreshCatalog: { entries }, onRefresh: { _ in })
                    fatalError("Missing package must not install")
                } catch ExtensionCatalog.Failure.missing {}
                expect(attempts == (entries.first?.version == latest.version ? 2 : 1), "Do not loop or retry a retired version")
            }
            do {
                _ = try await ExtensionCatalog.downloadCurrent(previous, load: { _ in throw ExtensionCatalog.Failure.mismatch },
                    refreshCatalog: { fatalError("Never retry integrity errors") }, onRefresh: { _ in })
                fatalError("Digest mismatch must fail")
            } catch ExtensionCatalog.Failure.mismatch {}
            expect((try? ExtensionCatalog.verify(signed + Data([32]), publicKey: publicKey)) == nil, "Reject altered catalog")
            expect((try? ExtensionCatalog.verify(signed)) == nil, "Reject foreign catalog key")
            expect((try? ExtensionCatalog.unpack(data, entry: index[0], in: root)) == nil, "Reject mismatched archive digest")
            let catalog = ShelfExtension.catalog(scripts: [script, workflow], defaults: defaults)
            expect(catalog.isEmpty, "Standalone actions are ignored")
            let installed = script
            let file = ShelfItem(content: .file(installed))
            let text = ShelfItem(content: .text("hello"))
            try ExtensionAPI.validateMinimum("0.2.1")
            expect(ExtensionAPI.requirement("0.2.1", current: "0.2.1") == nil, "Accept matching minimum")
            expect(ExtensionAPI.requirement("0.2.10", current: "0.2.9") != nil, "Compare components numerically")
            for invalid in ["1.0", "1.0.0-beta", "01.2.3", "1X2X3"] {
                do { try ExtensionAPI.validateMinimum(invalid); fatalError("Invalid minimum") }
                catch ExtensionAPI.Failure.invalid {}
            }
            let dataRoot = root.appendingPathComponent("Extension Data")
            typealias Field = ExtensionSettings.Field
            let schema = Data("""
            [
              {"type":"string","label":"Name","key":"name"},
              {"type":"password","label":"Token","key":"token","required":true},
              {"type":"boolean","label":"Enabled","key":"active","default":true},
              {"type":"number","label":"Scale","key":"scale","default":1.5},
              {"type":"select","label":"Color","key":"color","options":["blue","red"],"default":"red"},
              {"type":"file","label":"Input","key":"input"},
              {"type":"directory","label":"Destination","key":"output"},
              {"type":"multiline","label":"Notes","key":"notes"}
            ]
            """.utf8)
            let fields = try JSONDecoder().decode([Field].self, from: schema)
            try Field.validate(fields)
            do { try Field.validate(fields + fields); fatalError("Duplicate keys") }
            catch ExtensionAPI.Failure.invalid {}
            for invalid in [#"{"type":"password","key":"key","label":"Key","default":"bad"}"#,
                            #"{"type":"select","key":"key","label":"Test","options":["a","a"]}"#,
                            #"{"type":"number","key":"key","label":"Test","default":"1"}"#] {
                let field = try JSONDecoder().decode(Field.self, from: Data(invalid.utf8))
                do { try Field.validate([field]); fatalError("Invalid preset") }
                catch ExtensionAPI.Failure.invalid {}
            }
            var tokens = [String:String]()
            let vault = ExtensionSettings.Vault(read: { _ in tokens }, write: { _, value in tokens = value })
            let store = ExtensionSettings.Store(id: "test.fields", defaults: defaults, vault: vault)
            do { _ = try store.input(fields); fatalError("Missing required field") }
            catch ExtensionSettings.Failure.field("Token") {}
            let draft = ["token":"fake-token", "active":"false", "notes":"a\nb", "input":installed.path, "output":folder.path]
            try store.save(fields, edits: draft)
            let values = try store.input(fields)
            let encoded = try JSONEncoder().encode(values)
            let output = try JSONSerialization.jsonObject(with: encoded) as! [String:Any]
            expect(output["scale"] as? Double == 1.5 && output["active"] as? Bool == false, "Send typed values")
            expect(output["color"] as? String == "red" && output["name"] == nil, "Apply defaults and omit empty fields")
            expect(output["notes"] as? String == "a\nb" && output["input"] as? String == installed.path &&
                   output["output"] as? String == folder.path, "Send multiline strings and paths")
            expect(output["token"] as? String == "fake-token" &&
                   !String(describing: defaults.persistentDomain(forName: suite)).contains("fake-token"), "Keep secrets out of defaults")
            var failing = store
            failing.vault.write = { _, _ in throw ExtensionSettings.Failure.keychain }
            do { try failing.save(fields, edits: ["token":"other", "name":"lost"]); fatalError("Write failure") }
            catch ExtensionSettings.Failure.keychain {}
            let unchanged = try store.input(fields)
            expect(unchanged == values, "Do not partially save changes")
            try store.remove(keepingData: true)
            do { _ = try store.input(fields); fatalError("Reinstall requires consent") }
            catch ExtensionSettings.Failure.review {}
            try store.save(fields, edits: store.draft(fields))
            let restoredValues = try store.input(fields)
            expect(restoredValues == values, "Confirm kept data")
            try store.remove(keepingData: false)
            expect(!store.hasData && tokens.isEmpty, "Forget removed settings and secrets")
            var updates = [Double]()
            let progress = ActionContext(id: UUID(), report: { value, _ in if let value { updates.append(value) } }, copied: {})
            var stream = ExtensionAPI.ResponseStream()
            let reply = "{\"status\":\"success\",\"items\":[]}\n"
            let events = "{\"status\":\"progress\",\"progress\":0.25}\n{\"status\":\"progress\",\"progress\":0.75}\n"
            for byte in (events + reply).utf8 { try stream.append(Data([byte]), context: progress) }
            expect(updates == [0.25, 0.75] && stream.result == Data(reply.utf8), "Read final JSON after fragmented progress")
            do {
                var multiline = ExtensionAPI.ResponseStream()
                try multiline.append(Data("{\n\"status\":\"success\"}\n".utf8), context: progress)
                fatalError("Multiline events are invalid")
            } catch ExtensionAPI.Failure.response {}
            var malformed = ExtensionAPI.ResponseStream()
            do {
                try malformed.append(Data("{\"status\":\"progress\",\"progress\":2}\n".utf8), context: progress)
                fatalError("Out-of-range progress")
            } catch ExtensionAPI.Failure.response {}
            let examples = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("Tests/Fixtures/Extensions")
            for (name, expected) in [("Count", "1"), ("Names", installed.lastPathComponent), ("Paths", installed.path)] {
                let packageURL = examples.appendingPathComponent(name + ".plupoextension")
                try ShelfUserAction.install(packageURL, in: folder)
                let copy = folder.appendingPathComponent(packageURL.lastPathComponent)
                let entry = ShelfExtension.catalog(scripts: [copy], defaults: defaults)[0]
                let package = entry.package
                expect(!entry.settings.enabled && !package.manifest.accepts(text), "Respect opt-in and accepted types")
                do {
                    try ShelfUserAction.install(packageURL, in: folder)
                    fatalError("Existing packages must not be overwritten")
                } catch {}
                try ShelfUserAction.install(packageURL, in: folder, replacing: copy)
                expect(ShelfUserAction.isAction(copy, in: folder), "Explicit replacement keeps a usable package")
                var custom = entry
                expect(!entry.settings.pinnedToMenu, "Packages default to Extensions")
                custom.settings.pinnedToMenu = true
                custom.settings.enabled = true
                custom.settings.name = "Files only"
                custom.settings.filter = .files
                custom.save(to: defaults)
                func reloadEntry() -> ShelfExtension { ShelfExtension.catalog(scripts: [copy], defaults: defaults)[0] }
                custom.settings.enabled = false
                custom.save(to: defaults)
                expect(!reloadEntry().settings.enabled && reloadEntry().name == "Files only", "Disabling preserves customization")
                custom.settings.enabled = true
                custom.save(to: defaults)
                try ShelfUserAction.install(packageURL, in: folder, replacing: copy)
                let restored = reloadEntry()
                expect(restored.settings.pinnedToMenu && restored.name == "Files only" && restored.matches([file]) &&
                    !restored.matches([file, ShelfItem(content: .file(folder))]), "Filter the entire selection")
                let returned = try await ExtensionAPI.run(package, items: [file], sources: [file.exportSource!], context: progress, dataRoot: dataRoot)
                if name == "Names" { expect(updates.last == 0.64, "Read progress from a running script") }
                if name == "Names" {
                    let data = try ExtensionAPI.dataDirectory(for: package.manifest.id, in: dataRoot)
                    let marker = data.appendingPathComponent("last")
                    let previous = try String(contentsOf: marker, encoding: .utf8)
                    expect(!files.fileExists(atPath: previous), "Clean scratch files after successful delivery")
                    try ShelfUserAction.install(packageURL, in: folder, replacing: copy)
                    _ = try await ExtensionAPI.run(package, items: [file], sources: [file.exportSource!], dataRoot: dataRoot)
                    let next = try String(contentsOf: marker, encoding: .utf8)
                    expect(previous != next && !files.fileExists(atPath: next), "Keep data across updates and renew scratch path")
                    let future = root.appendingPathComponent("Future.plupoextension")
                    try files.copyItem(at: packageURL, to: future)
                    let json = future.appendingPathComponent("manifest.json")
                    var spec = try JSONSerialization.jsonObject(with: Data(contentsOf: json)) as! [String: Any]
                    spec["accepts"] = ["text"]
                    spec["output"] = "files"
                    spec["settings"] = [["type":"number", "key":"scale", "label":"Scale", "default":1.5] as [String:Any]]
                    try JSONSerialization.data(withJSONObject: spec).write(to: json)
                    let exported = try await ExtensionAPI.run(ExtensionAPI.Package(future), items: [text],
                                                              sources: [text.exportSource!], dataRoot: dataRoot)
                    guard case .file(let resultURL) = exported.first?.content,
                          PlupoTemporaryFiles.isInside(resultURL, root: PlupoTemporaryFiles.session)
                    else { fatalError("Expected temporary result") }
                    var first = entry.newProfile()
                    first.settings.name = "Server 1"
                    first.settings.destination = .clipboard
                    first.save(to: defaults)
                    var second = entry.newProfile()
                    second.settings.name = "Server 2"
                    second.save(to: defaults)
                    let profiles = ShelfExtension.catalog(scripts: [copy], defaults: defaults)
                    expect(profiles.map(\.id) == [entry.id, first.id, second.id], "One package provides independent actions")
                    expect(profiles[1].profile.destination == "clipboard" && profiles[2].profile.destination == "shelf",
                           "Keep profile output choices separate")
                    let secondStore = ExtensionSettings.Store(id: second.storageID, defaults: defaults)
                    let firstStore = ExtensionSettings.Store(id: first.storageID, defaults: defaults)
                    let testPackage = try ExtensionAPI.Package(future)
                    try firstStore.save(testPackage.manifest.fields, edits: ["scale": "3"])
                    try secondStore.save(testPackage.manifest.fields, edits: ["scale": "4"])
                    for action in [first, second] {
                        let results = try await ExtensionAPI.run(testPackage, items: [text], sources: [text.exportSource!],
                                                                profile: action.profile, dataRoot: dataRoot, defaults: defaults)
                        guard case .file(let url) = results.first?.content else { fatalError("Missing profile output") }
                        let folder = ExtensionAPI.dataURL(for: action.storageID, in: dataRoot)
                        let marker = try String(contentsOf: folder.appendingPathComponent("profile"), encoding: .utf8)
                        expect(marker == action.name, "Each profile gets its own data directory")
                        try files.removeItem(at: url.deletingLastPathComponent())
                    }
                    func mockTrash(_ url: URL) throws { try files.moveItem(at: url, to: root.appendingPathComponent(UUID().uuidString)) }
                    try first.deleteProfile(in: defaults, dataRoot: dataRoot, trash: mockTrash)
                    expect(!firstStore.hasData && secondStore.hasData && reloadEntry().profiles(in: defaults).map(\.id) == [second.id],
                           "Deleting a profile preserves its siblings and package")
                    try second.deleteProfile(in: defaults, dataRoot: dataRoot, trash: mockTrash)
                    let contents = try String(contentsOf: resultURL, encoding: .utf8)
                    expect(contents == "hello" && PlupoTemporaryFiles.kind(of: resultURL) == .imported,
                           "A returned temporary file remains readable after the script exits")
                    try files.removeItem(at: resultURL.deletingLastPathComponent())
                    spec["minimumAppVersion"] = "9999.0.0"
                    try JSONSerialization.data(withJSONObject: spec).write(to: json)
                    do { try ShelfUserAction.install(future, in: folder, replacing: copy); fatalError("Incompatible update") }
                    catch ExtensionAPI.Failure.upgrade(let version) { expect(version == "9999.0.0", "Show required version") }
                }
                guard case .text(let result) = returned.first?.content else { fatalError("Missing API result") }
                expect(result == expected, "Unexpected output from \(name)")
                let board = NSPasteboard.withUniqueName()
                defer { board.releaseGlobally() }
                expect(restored.settings.destination == .shelf, "Default to shelf")
                custom.settings.destination = .clipboard
                custom.save(to: defaults)
                let destination = reloadEntry().settings.destination
                let remaining = try destination.deliver(returned, to: board)
                expect(remaining.isEmpty && board.string(forType: .string) == expected, "Copy without shelf cards")
                let count = board.changeCount
                _ = try destination.deliver([], to: board)
                let discarded = try ShelfExtension.Destination.discard.deliver(returned, to: board)
                let onShelf = try ShelfExtension.Destination.shelf.deliver(returned, to: board)
                expect(discarded.isEmpty && onShelf.count == 1 && board.changeCount == count, "Respect existing clipboard")
                _ = try destination.deliver(returned + [file], to: board)
                expect(board.pasteboardItems?.count == 2 && board.pasteboardItems?.last?.string(forType: .fileURL) != nil, "Preserve mixed results")
                try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: package.executable.path)
                do {
                    _ = try ExtensionAPI.Package(copy)
                    fatalError("A package with no execute permission must be rejected")
                } catch ExtensionAPI.Failure.permissions {}
                try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: package.executable.path)
                expect(ShelfUserAction.isAction(copy, in: folder), "Accept private executable scripts")
                defaults.removeObject(forKey: keyName)
                let savedData = ExtensionAPI.dataURL(for: package.manifest.id, in: dataRoot)
                if name == "Paths" { _ = try ExtensionAPI.dataDirectory(for: package.manifest.id, in: dataRoot) }
                if name == "Names" {
                    let cancelled = try reopened.remove(entry, dataRoot: dataRoot, confirm: { .cancel },
                                                        choose: { fatalError("Unexpected permission request") })
                    expect(!cancelled && files.fileExists(atPath: savedData.path) && reloadEntry().settings.enabled, "Keep data on cancellation")
                }
                let cancelledRemoval = try reopened.remove(entry, dataRoot: dataRoot, confirm: { .trashData }, choose: { nil }, trash: { _ in fatalError("Cancelled") })
                expect(!cancelledRemoval && reloadEntry().name == custom.name, "Cancellation keeps settings")
                _ = try access.perform(choose: choose) { _ in }
                do {
                    _ = try reopened.remove(entry, dataRoot: dataRoot, confirm: { .trashData }, choose: choose, trash: { _ in throw CocoaError(.fileWriteUnknown) })
                    fatalError("Expected trash failure")
                } catch let error as CocoaError where error.code == .fileWriteUnknown {}
                expect(reloadEntry().settings.pinnedToMenu && reloadEntry().settings.enabled, "Failed removal keeps settings")
                let previousPrompts = prompts
                let expectedPath = copy.resolvingSymlinksInPath().path
                var trashed: String?
                var confirmations = 0
                let removed = try reopened.remove(entry, dataRoot: dataRoot, confirm: {
                    confirmations += 1
                    return .keepData
                }, choose: choose, trash: {
                    trashed = $0.resolvingSymlinksInPath().path
                    try files.moveItem(at: $0, to: root.appendingPathComponent(UUID().uuidString))
                })
                expect(removed && prompts == previousPrompts && trashed == expectedPath,
                       "Remove only the selected extension without asking for the folder again")
                try ShelfUserAction.install(packageURL, in: folder)
                expect(confirmations == (name == "Names" ? 1 : 0), "Only prompt for nonempty data")
                if name == "Names" {
                    expect(files.fileExists(atPath: savedData.appendingPathComponent("last").path), "Preserve data on reinstall")
                    let expectedData = savedData.resolvingSymlinksInPath().path
                    var moved: [String] = []
                    _ = try reopened.remove(reloadEntry(), dataRoot: dataRoot, confirm: { .trashData }, choose: choose, trash: {
                        moved.append($0.resolvingSymlinksInPath().path)
                        try files.moveItem(at: $0, to: root.appendingPathComponent(UUID().uuidString))
                    })
                    expect(moved == [expectedPath, expectedData], "Trash package then data \(moved)")
                    try ShelfUserAction.install(packageURL, in: folder)
                }
                expect(!files.fileExists(atPath: savedData.path), "Leave no unused data folder")
                let fresh = reloadEntry()
                expect(fresh.name == entry.title && !fresh.settings.enabled && !fresh.settings.pinnedToMenu &&
                       fresh.settings.filter == .all, "Reinstall starts with package defaults")
                let json = copy.appendingPathComponent("manifest.json")
                let original = try String(contentsOf: json, encoding: .utf8)
                for invalid in [original.replacingOccurrences(of: "main.", with: "../main."),
                                original.replacingOccurrences(of: "apiVersion\": 1", with: "apiVersion\": 2")] {
                    try invalid.write(to: json, atomically: true, encoding: .utf8)
                    expect(!ShelfUserAction.isAction(copy, in: folder), "Reject traversal and unknown API versions")
                }
            }
            let future = Data(#"{"status":"success","items":[{"type":"text","text":"ok","extra":42}],"other":true}"#.utf8)
            let accepted = try ExtensionAPI.decode(future, output: "text")
            expect(accepted.count == 1, "Ignore optional response fields")
            expect((try? ExtensionAPI.decode(future, output: "files")) == nil, "Enforce output contract")
            expect((try? ExtensionAPI.decode(Data(count: ExtensionAPI.limit + 1), output: "text")) == nil,
                   "Reject oversized output")
        }
        print("Passed \(checks) extension checks")
    }
}
