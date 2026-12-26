import CryptoKit
import AppKit

@main
struct ExtensionRegressionTests {
    @MainActor static func verifyStop(package: URL, root: URL, item: ShelfItem) async throws {
        for cancel in [true, false] {
            let folder = root.appendingPathComponent(UUID().uuidString + ".plupoextension")
            try FileManager.default.copyItem(at: package, to: folder)
            let script = try ExtensionAPI.Package(folder).executable
            let manifest = folder.appendingPathComponent("manifest.json")
            var spec = try JSONSerialization.jsonObject(with: Data(contentsOf: manifest)) as! [String: Any]
            spec["execution"] = ["entrypoint": script.lastPathComponent, "timeout": cancel ? 8 : 1] as [String: Any]
            try JSONSerialization.data(withJSONObject: spec).write(to: manifest)
            try Data("""
            #!/usr/bin/env python3
            import json, sys, time, pathlib
            paths = json.load(sys.stdin)["paths"]
            root = pathlib.Path(paths["extension"])
            flag = pathlib.Path(paths["running"])
            assert flag.exists()
            (root / "started").touch()
            for _ in range(500):
                if not flag.exists():
                    (root / "stopped").touch()
                    break
                time.sleep(0.01)
            """.utf8).write(to: script)
            func waitFor(_ name: String) async throws {
                for _ in 0..<300 {
                    if FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path) { return }
                    try await Task.sleep(for: .milliseconds(10))
                }
                fatalError("Extension never \(name)")
            }
            let run = Task { @MainActor in
                try await ExtensionAPI.run(ExtensionAPI.Package(folder), items: [item], dataRoot: root)
            }
            try await waitFor("started")
            if cancel { run.cancel() }
            do { _ = try await run.value; fatalError("Unexpected success") }
            catch is CancellationError where cancel {}
            catch ExtensionAPI.Failure.timeout where !cancel {}
            try await waitFor("stopped")
        }
    }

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
            let probe = root.appendingPathComponent("probe.sh")
            for header in ["#!/bin/sh", "#! /usr/bin/env sh", "#!/usr/bin/env -S python3 -I"] {
                try Data((header + "\nexit 1\n").utf8).write(to: probe)
                try ExtensionAPI.checkInterpreter(probe, path: "/bin")
            }
            for header in ["#!/usr/bin/env plupo-no-runtime", "#!/bin/plupo-no-runtime"] {
                try Data((header + "\n").utf8).write(to: probe)
                do {
                    try ExtensionAPI.checkInterpreter(probe, path: "/bin:/usr/bin")
                    fatalError("Missing runtime accepted")
                } catch ExtensionAPI.Failure.interpreter(let name) {
                    expect(name.hasSuffix("plupo-no-runtime"), "Identify missing runtime")
                }
            }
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
            {"catalogVersion":2,"extensions":[{"id":"org.plupo.names","version":"1.10.0",
            "downloadURL":"https://planetic-labs.github.io/plupo-extensions/org.plupo.names-1.10.0.zip",
            "name":"File Names","description":"Test","author":"Test","icon":"doc","entrypoint":"main.py","sha256":"0000000000000000000000000000000000000000000000000000000000000000"}]}
            """.utf8)
            let signed = try key.signature(for: data) + data
            let publicKey = key.publicKey.rawRepresentation
            let obsolete = Data(String(decoding: data, as: UTF8.self).replacingOccurrences(of: "Version\":2", with: "Version\":1").utf8)
            let oldIndex = try key.signature(for: obsolete) + obsolete
            expect((try? ExtensionCatalog.verify(oldIndex, publicKey: publicKey)) == nil, "Reject obsolete signed indexes")
            let index = try ExtensionCatalog.verify(signed, publicKey: publicKey)
            expect(index.count == 1 && index[0].newer(than: "1.9.9") && !index[0].newer(than: "2.0.0"), "Compare numeric versions")
            let latest = index[0]
            let previous = ExtensionCatalog.Entry(id: latest.id, name: latest.name, description: latest.description,
                author: latest.author, version: "1.9.9", icon: latest.icon, entrypoint: latest.entrypoint,
                sha256: "old", downloadURL: root.appendingPathComponent("old.zip"))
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
              {"type":"number","label":"Scale","key":"scale","default":1.5,"min":1,"max":5,"placeholder":"1–5","description":"Scale factor"},
              {"type":"select","label":"Color","key":"color","options":["blue","red"],"default":"red"},
              {"type":"file","label":"Input","key":"input"},
              {"type":"directory","label":"Destination","key":"output"},
              {"type":"multiline","label":"Notes","key":"notes"}
            ]
            """.utf8)
            let fields = try JSONDecoder().decode([Field].self, from: schema)
            try Field.validate(fields)
            expect((try? fields[3].parse("6")) == nil && (try? fields[3].parse("1")) != nil, "Enforce inclusive numeric bounds")
            do { try Field.validate(fields + fields); fatalError("Duplicate keys") }
            catch ExtensionAPI.Failure.invalid {}
            for invalid in [#"{"type":"number","key":"key","label":"Test","min":1,"default":0}"#,
                            #"{"type":"number","key":"key","label":"Test","min":3,"max":2}"#,
                            #"{"type":"password","key":"key","label":"Key","default":"bad"}"#,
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
            let terminal = try stream.finish()
            guard case .success(let items?) = terminal else { fatalError("Missing items") }
            expect(updates == [0.25, 0.75] && items.isEmpty, "Read final JSON after fragmented progress")
            do {
                var multiline = ExtensionAPI.ResponseStream()
                try multiline.append(Data("{\n\"status\":\"success\"}\n".utf8), context: progress)
                fatalError("Multiline events are invalid")
            } catch ExtensionAPI.Failure.result {}
            var malformed = ExtensionAPI.ResponseStream()
            do {
                try malformed.append(Data("{\"status\":\"progress\",\"progress\":2}\n".utf8), context: progress)
                fatalError("Out-of-range progress")
            } catch ExtensionAPI.Failure.result {}
            for badStream in [events, reply + reply, reply + events, ""] {
                var decoder = ExtensionAPI.ResponseStream()
                do {
                    try decoder.append(Data(badStream.utf8))
                    _ = try decoder.finish()
                    fatalError("Require one final result")
                } catch ExtensionAPI.Failure.response { expect(true, "Require one terminal event") }
            }
            var unterminated = ExtensionAPI.ResponseStream()
            try unterminated.append(Data((events + reply.dropLast()).utf8))
            let resultAtEOF = try unterminated.finish()
            guard case .success = resultAtEOF else { fatalError("Missing final event at EOF") }
            let examples = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("Tests/Fixtures/Extensions")
            for (name, expected) in [("Count", "1"), ("Names", installed.lastPathComponent), ("Paths", installed.path)] {
                let packageURL = examples.appendingPathComponent(name + ".plupoextension")
                try ShelfUserAction.install(packageURL, in: folder, defaults: defaults)
                let copy = folder.appendingPathComponent(packageURL.lastPathComponent)
                let entry = ShelfExtension.catalog(scripts: [copy], defaults: defaults)[0]
                let package = entry.package
                expect(entry.owner == .managed(.manual), "Record manual ownership")
                if name == "Count" {
                    try await verifyStop(package: packageURL, root: root, item: file)
                    expect(!ExtensionAPI.Failure.timeout.allowsRetry, "Avoid duplicate work after timeout")
                    do {
                        try ShelfUserAction.install(packageURL, in: folder, replacing: copy, source: .catalog, defaults: defaults)
                        fatalError("Catalog took over a manual installation")
                    } catch ExtensionAPI.Failure.invalid {}
                    let catalogFolder = root.appendingPathComponent("catalog")
                    try files.createDirectory(at: catalogFolder, withIntermediateDirectories: true)
                    let catalogDefaults = UserDefaults(suiteName: suite + ".catalog")!
                    defer { catalogDefaults.removePersistentDomain(forName: suite + ".catalog") }
                    let catalogCopy = catalogFolder.appendingPathComponent(packageURL.lastPathComponent)
                    try ShelfUserAction.install(packageURL, in: catalogFolder, source: .catalog, defaults: catalogDefaults)
                    try ShelfUserAction.install(packageURL, in: catalogFolder, replacing: catalogCopy, source: .catalog, defaults: catalogDefaults)
                    expect(ShelfExtension.catalog(scripts: [catalogCopy], defaults: catalogDefaults)[0].available, "Allow verified catalog updates")
                    try Data().write(to: catalogCopy.appendingPathComponent("helper.py"))
                    expect(!ShelfExtension.catalog(scripts: [catalogCopy], defaults: catalogDefaults)[0].available, "Reject unexpected catalog modules")
                    let registry = ExtensionInstallations(defaults: defaults)
                    expect(registry.owner(of: package.manifest.id) == .managed(.manual), "Retain manual ownership")
                    let externalDefaults = UserDefaults(suiteName: suite + ".external")!
                    defer { externalDefaults.removePersistentDomain(forName: suite + ".external") }
                    let external = ExtensionInstallations(defaults: externalDefaults)
                    expect(ShelfExtension.catalog(scripts: [copy], defaults: externalDefaults).isEmpty,
                           "An unregistered package cannot inherit an old installation")
                    let tool = root.appendingPathComponent("external-tool")
                    try files.copyItem(at: package.executable, to: tool)
                    try external.registerExternal(package, provider: "test", packageID: "tools/count", executable: tool)
                    func status() -> ExtensionInstallations.Status {
                        ShelfExtension.catalog(scripts: [copy], defaults: externalDefaults)[0].installationStatus
                    }
                    expect(status() == .ready, "Registered adapter is available")
                    do {
                        try ShelfUserAction.install(packageURL, in: folder, replacing: copy, source: .catalog, defaults: externalDefaults)
                        fatalError("Replaced external adapter")
                    } catch ExtensionAPI.Failure.invalid {}
                    do {
                        _ = try ExtensionInstallAccess(directory: folder, defaults: externalDefaults).remove(entry,
                            confirm: { fatalError("Unexpected prompt") }, choose: { fatalError("Unexpected picker") },
                            trash: { _ in fatalError("Trashed external adapter") })
                        fatalError("Removed external adapter")
                    } catch ExtensionAPI.Failure.invalid {}
                    let original = try Data(contentsOf: package.executable)
                    try (original + Data("\n".utf8)).write(to: package.executable)
                    expect(ShelfExtension.catalog(scripts: [copy], defaults: defaults)[0].installationStatus == .needsRegistration, "Invalidate a changed script")
                    expect(status() == .needsRegistration, "Adapter changes require resync")
                    try original.write(to: package.executable)
                    try files.removeItem(at: tool)
                    expect(status() == .unavailable, "External tool disappeared")
                    expect(files.fileExists(atPath: copy.path), "Keep registration separate from tool")
                }
                expect(!entry.settings.enabled && !package.manifest.accepts(text), "Respect opt-in and accepted types")
                do {
                    try ShelfUserAction.install(packageURL, in: folder, defaults: defaults)
                    fatalError("Existing packages must not be overwritten")
                } catch {}
                try ShelfUserAction.install(packageURL, in: folder, replacing: copy, defaults: defaults)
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
                try ShelfUserAction.install(packageURL, in: folder, replacing: copy, defaults: defaults)
                let restored = reloadEntry()
                expect(restored.settings.pinnedToMenu && restored.name == "Files only" && restored.matches([file]) &&
                    !restored.matches([file, ShelfItem(content: .file(folder))]), "Filter the entire selection")
                let returned = try await ExtensionAPI.run(package, items: [file], context: progress, dataRoot: dataRoot)
                if name == "Names" { expect(updates.last == 0.64, "Read progress from a running script") }
                if name == "Names" {
                    let data = try ExtensionAPI.dataDirectory(for: entry.storageID, in: dataRoot)
                    let marker = data.appendingPathComponent("last")
                    let previous = try String(contentsOf: marker, encoding: .utf8)
                    expect(!files.fileExists(atPath: previous), "Clean scratch files after successful delivery")
                    try ShelfUserAction.install(packageURL, in: folder, replacing: copy, defaults: defaults)
                    _ = try await ExtensionAPI.run(package, items: [file], dataRoot: dataRoot)
                    let next = try String(contentsOf: marker, encoding: .utf8)
                    expect(previous != next && !files.fileExists(atPath: next), "Keep data across updates and renew scratch path")
                    let future = root.appendingPathComponent("Future.plupoextension")
                    try files.copyItem(at: packageURL, to: future)
                    let json = future.appendingPathComponent("manifest.json")
                    var spec = try JSONSerialization.jsonObject(with: Data(contentsOf: json)) as! [String: Any]
                    var inherited = spec
                    inherited["input"] = ["types":["file"], "minItems":2, "maxItems":8]
                    inherited["execution"] = ["entrypoint":"main.py", "timeout":120]
                    inherited["homepage"] = "https://example.org"
                    inherited["repository"] = "https://example.org/repo"
                    inherited["license"] = "MIT"
                    inherited["actions"] = [
                        ["id":"join", "name":"Join", "input":["maxItems":3], "output":["destination":"clipboard"], "timeout":600],
                        ["id":"log", "name":"Log", "output":["types":[]]]
                    ] as [[String:Any]]
                    try JSONSerialization.data(withJSONObject: inherited).write(to: json)
                    let base = try ExtensionAPI.Package(future).manifest
                    let joined = base.rules(for: base.commands()[0])
                    expect(joined.input.types == [.file] && joined.input.minItems == 2 && joined.input.maxItems == 3,
                           "Merge selection fields independently")
                    expect(joined.output.types == [.text] && joined.destination() == .clipboard &&
                           joined.destination(preference: .shelf) == .shelf, "User choice wins over command default")
                    expect(joined.timeout == 600 && base.rules(for: base.commands()[1]).timeout == 120,
                           "Per-action timeout and package default")
                    expect(base.rules(for: base.commands()[1]).destination(preference: .clipboard) == .discard,
                           "No results cannot change the clipboard")
                    inherited["output"] = ["types":[], "destination":"discard"]
                    inherited["actions"] = [["id":"count", "name":"Count", "output":["types":["text"]]]]
                    try JSONSerialization.data(withJSONObject: inherited).write(to: json)
                    expect(custom.settings.resultDestination == nil && restored.settings.resultDestination == nil,
                           "An inherited destination stays unset across updates")
                    let count = ShelfExtension.catalog(scripts: [future], defaults: defaults)[0].commands[0]
                    expect(count.profile.destination == .shelf, "Do not discard output added by a command")
                    var multi = spec
                    let width: [String: Any] = ["key":"width", "type":"number", "label":"Width", "min":1, "default":20]
                    let resize: [String: Any] = ["id":"resize", "name":"Resize", "parameters":[width]]
                    let inspect: [String: Any] = ["id":"inspect", "name":"Inspect", "input":["types":["text"]]]
                    multi["actions"] = [resize, inspect]
                    multi["localizations"] = ["fr":["actions":["resize":["name":"Redimensionner"]]]]
                    try JSONSerialization.data(withJSONObject: multi).write(to: json)
                    let tools = try ExtensionAPI.Package(future)
                    expect(tools.manifest.commands(for: "fr")[0].name == "Redimensionner", "Translate action titles")
                    var available = ShelfExtension.catalog(scripts: [future], defaults: defaults)[0]
                    expect(!available.available && !available.settings.enabled && available.settings.name.isEmpty, "Do not grant settings to another package with the same ID")
                    available = ShelfExtension(package: tools, owner: entry.owner, installationStatus: .ready,
                                               title: entry.title, description: entry.description, settings: custom.settings)
                    available.settings.filter = .all
                    available.settings.actionPins["inspect"] = false
                    let commands = available.commands
                    expect(commands.count == 2 && commands[0].id != commands[1].id &&
                           commands[0].storageID == commands[1].storageID, "Distinct commands share profile settings")
                    expect(commands[0].matches([file]) && !commands[1].matches([file]) && commands[1].matches([text]),
                           "Per-action input filters")
                    expect(commands[0].isPinned && !commands[1].isPinned, "Independent action pins")
                    available.settings.actionEnabled["resize"] = false
                    expect(available.commands.count == 1, "Hide individual actions")
                    let resized = try await ExtensionAPI.run(tools, items: [file], actionID: "resize",
                                                            parameters: ["width":"42"], dataRoot: dataRoot)
                    let again = try await ExtensionAPI.run(tools, items: [file], actionID: "resize", dataRoot: dataRoot)
                    let inspected = try await ExtensionAPI.run(tools, items: [text], actionID: "inspect", dataRoot: dataRoot)
                    expect(resized.first?.title == "resize:42" && again.first?.title == "resize:20" &&
                           inspected.first?.title == "inspect:0", "Typed parameters are scoped to one invocation")
                    do {
                        _ = try await ExtensionAPI.run(tools, items: [file], actionID: "resize",
                                                       parameters: ["width":"0"], dataRoot: dataRoot)
                        fatalError("Invalid parameter accepted")
                    } catch ExtensionSettings.Failure.field {}
                    var single = spec
                    single["parameters"] = [width]
                    try JSONSerialization.data(withJSONObject: single).write(to: json)
                    let once = try await ExtensionAPI.run(ExtensionAPI.Package(future), items: [file], dataRoot: dataRoot)
                    expect(once.first?.title == "default:20", "Single-action parameters")
                    var translated = spec
                    translated["settings"] = [["key":"format", "type":"select", "label":"Format", "options":["raw", "html"]] as [String:Any]]
                    translated["localizations"] = [
                        "fr": ["name":"Noms", "settings":["format":["label":"Type", "options":["raw":"Brut"]]]] as [String:Any],
                        "fr-CA": ["settings":["format":["description":"Choisir le format"]]]
                    ]
                    try JSONSerialization.data(withJSONObject: translated).write(to: json)
                    let localized = try ExtensionAPI.Package(future).manifest
                    let field = localized.localizedFields(for: "fr_CA")[0]
                    expect(field.label == "Type" && field.description == "Choisir le format", "Merge regional translations")
                    expect(field.optionLabels["raw"] == "Brut" && (try? field.parse("raw")) == .text("raw"), "Keep option values stable")
                    expect(localized.localizedFields(for: "de")[0].label == "Format", "Fall back to base text")
                    let invalidFields: [(String, Any, String)] = [
                        ("localizations", ["fr":["settings":["unknown":["label":"Test"]]]], "localizations.fr.settings.unknown"),
                        ("localizations", ["fr":["nme":"Test"]], "localizations.fr.nme"),
                        ("actions", [["id":"go", "name":"Go", "timeout":0]], "actions.0.timeout"),
                        ("actions", [["id":"go", "name":"Go", "timeout":3601]], "actions.0.timeout"),
                        ("homepage", "file:///tmp", "homepage"),
                        ("repository", "https://user@example.com", "repository"),
                        ("license", " ", "license"),
                        ("actions", [resize, resize], "actions"),
                        ("actions", [String](), "actions"),
                        ("parameters", [width, width], "parameters"),
                        ("apiVersion", 2, "apiVersion"),
                        ("apiVersion", "1", "apiVersion"),
                        ("input", ["types": ["file", "file"]], "input.types"),
                        ("input", ["types": ["text"], "minItems": 4, "maxItems": 2], "input.maxItems"),
                        ("output", ["types": [], "destination": "clipboard"], "output.destination"),
                        ("output", ["types": ["text", "text"]], "output.types"),
                        ("execution", ["entrypoint": "main.py", "timeout": 3601], "execution.timeout"),
                        ("execution", ["entrypoint": "main.py", "timout": 1], "execution.timout"),
                        ("version", "1.01.0", "version")
                    ]
                    for (field, invalid, expectedKey) in invalidFields {
                        var bad = spec
                        bad[field] = invalid
                        try JSONSerialization.data(withJSONObject: bad).write(to: json)
                        do { _ = try ExtensionAPI.Package(future); fatalError("Bad manifest accepted") }
                        catch ExtensionAPI.Failure.manifest(let key) { expect(key == expectedKey, "Report the exact manifest field") }
                    }
                    spec["input"] = ["types": ["link"], "maxItems": 1]
                    spec["output"] = ["types": ["link"], "destination": "clipboard"]
                    try JSONSerialization.data(withJSONObject: spec).write(to: json)
                    let link = URL(string: "https://example.org/a?b=c")!
                    let linkPackage = try ExtensionAPI.Package(future)
                    expect(linkPackage.manifest.destination == .clipboard, "Respect default destination")
                    expect(!linkPackage.manifest.input.allows(2), "Enforce selection limit")
                    let links = try await ExtensionAPI.run(linkPackage, items: [ShelfItem(content: .link(link, title: nil))],
                                                           source: .quickAction, dataRoot: dataRoot)
                    guard case .link(let target, let title) = links.first?.content else { fatalError("Missing web link") }
                    expect(target == link && title == "Example", "Return a link card without parsing a webloc")
                    let linkBoard = NSPasteboard.withUniqueName()
                    defer { linkBoard.releaseGlobally() }
                    _ = try ShelfExtension.Destination.clipboard.deliver(links, to: linkBoard)
                    expect(linkBoard.string(forType: .URL) == link.absoluteString, "Copy a clickable link")
                    spec["input"] = ["types": ["text"]]
                    spec["output"] = ["types": ["file"]]
                    spec["settings"] = [["type":"number", "key":"scale", "label":"Scale", "default":1.5] as [String:Any]]
                    try JSONSerialization.data(withJSONObject: spec).write(to: json)
                    let exported = try await ExtensionAPI.run(ExtensionAPI.Package(future), items: [text], dataRoot: dataRoot)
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
                    expect(profiles[1].profile.destination == .clipboard && profiles[2].profile.destination == .shelf,
                           "Keep profile output choices separate")
                    let secondStore = ExtensionSettings.Store(id: second.storageID, defaults: defaults)
                    let firstStore = ExtensionSettings.Store(id: first.storageID, defaults: defaults)
                    let testPackage = try ExtensionAPI.Package(future)
                    try firstStore.save(testPackage.manifest.fields, edits: ["scale": "3"])
                    try secondStore.save(testPackage.manifest.fields, edits: ["scale": "4"])
                    for action in [first, second] {
                        let results = try await ExtensionAPI.run(testPackage, items: [text],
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
                    spec["requires"] = ["plupo": "9999.0.0"]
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
                let savedData = ExtensionAPI.dataURL(for: entry.storageID, in: dataRoot)
                if name == "Paths" { _ = try ExtensionAPI.dataDirectory(for: entry.storageID, in: dataRoot) }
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
                try ShelfUserAction.install(packageURL, in: folder, defaults: defaults)
                expect(confirmations == (name == "Names" ? 1 : 0), "Only prompt for nonempty data")
                if name == "Names" {
                    expect(files.fileExists(atPath: savedData.appendingPathComponent("last").path), "Preserve data on reinstall")
                    let expectedData = savedData.resolvingSymlinksInPath().path
                    var moved: [String] = []
                    do {
                        _ = try reopened.remove(reloadEntry(), dataRoot: dataRoot, confirm: { .trashData }, choose: choose, trash: {
                            guard $0.resolvingSymlinksInPath().path == expectedPath else { throw CocoaError(.fileWriteUnknown) }
                            moved.append(expectedPath)
                            try files.moveItem(at: $0, to: root.appendingPathComponent(UUID().uuidString))
                        })
                        fatalError("Missing cleanup failure")
                    } catch let error as CocoaError where error.code == .fileWriteUnknown {}
                    expect(ExtensionInstallAccess.pending(defaults) == [package.manifest.id], "Record interrupted cleanup")
                    do {
                        try ShelfUserAction.install(packageURL, in: folder, defaults: defaults)
                        fatalError("Installed over pending cleanup")
                    } catch ExtensionAPI.Failure.invalid {}
                    try reopened.finishCleanup(id: package.manifest.id, dataRoot: dataRoot, trash: {
                        moved.append($0.resolvingSymlinksInPath().path)
                        try files.moveItem(at: $0, to: root.appendingPathComponent(UUID().uuidString))
                    })
                    expect(moved == [expectedPath, expectedData], "Trash package then data \(moved)")
                    try ShelfUserAction.install(packageURL, in: folder, defaults: defaults)
                }
                expect(!files.fileExists(atPath: savedData.path), "Leave no unused data folder")
                let fresh = reloadEntry()
                expect(fresh.name == entry.title && !fresh.settings.enabled && !fresh.settings.pinnedToMenu &&
                       fresh.settings.filter == .all, "Reinstall starts with package defaults")
                let json = copy.appendingPathComponent("manifest.json")
                let original = try String(contentsOf: json, encoding: .utf8)
                for invalid in [original.replacingOccurrences(of: "main.", with: "../main."),
                                original.replacingOccurrences(of: "execution", with: "unknown")] {
                    try invalid.write(to: json, atomically: true, encoding: .utf8)
                    expect(!ShelfUserAction.isAction(copy, in: folder), "Reject traversal and missing execution")
                }
            }
            func decode(_ data: Data, output: [ExtensionAPI.Reply.Item.Kind]) throws -> [ShelfItem] {
                var stream = ExtensionAPI.ResponseStream()
                try stream.append(data)
                return try ExtensionAPI.cards(from: stream.finish(), output: .init(types: output, destination: nil))
            }
            let empty = Data(#"{"status":"success"}"#.utf8)
            let denied = Data(#"{"status":"error","message":"Denied","code":"AUTH","retryable":false}"#.utf8)
            do { _ = try decode(denied, output: []); fatalError("Expected failure") }
            catch let failure as ExtensionAPI.Failure {
                expect(!failure.allowsRetry && failure.localizedDescription == "[AUTH] Denied", "Preserve error policy")
            }
            let nothing = try decode(empty, output: [])
            expect(nothing.isEmpty, "A no-output action can omit items")
            expect((try? decode(empty, output: [.file, .text, .link])) == nil, "Require items when results are declared")
            for bad in ["file:///tmp/test", "custom:run", "https:///empty", "abc"] {
                let response = Data(#"{"status":"success","items":[{"type":"link","url":"\#(bad)"}]}"#.utf8)
                do { _ = try decode(response, output: [.file, .text, .link]); fatalError("Invalid link accepted") }
                catch ExtensionAPI.Failure.result(let field) { expect(field == "items[0].url", "Identify invalid URL field") }
            }
            let future = Data(#"{"status":"success","items":[{"type":"text","text":"ok","extra":42}],"other":true}"#.utf8)
            expect((try? decode(future, output: [.text])) == nil, "Reject unknown response fields")
            for bad in [#"{"status":"success","items":[{"type":"text","text":"ok","path":"x"}]}"#,
                        #"{"status":"success","progress":1}"#, #"{"status":"success","items":null}"#] {
                expect((try? decode(Data(bad.utf8), output: [.text])) == nil, "Reject mismatched event fields")
            }
            for (json, field) in [
                (#"{"status":"progress","message":null}"#, "message"),
                (#"{"status":"error","message":"Oops","retryable":null}"#, "retryable"),
                (#"{"status":"success","items":[{"type":"link","url":"https://example.org","title":null}]}"#, "items[0].title"),
                (#"{"status":"success","items":[{"type":"text","text":"ok","extra":42}]}"#, "items[0].extra")
            ] {
                do { _ = try decode(Data(json.utf8), output: [.text, .link]); fatalError("Invalid field accepted") }
                catch ExtensionAPI.Failure.result(let path) { expect(path == field, "Identify invalid field: " + field) }
            }
            let entries = Array(repeating: #"{"type":"text","text":"🍏"}"#, count: ExtensionAPI.maxItems)
            let batch = entries.joined(separator: ",")
            let full = try decode(Data(#"{"status":"success","items":[\#(batch)]}"#.utf8), output: [.text])
            expect(full.count == ExtensionAPI.maxItems, "Accept exactly 100 items")
            do {
                _ = try decode(Data(#"{"status":"success","items":[\#(batch),{}]}"#.utf8), output: [.text])
                fatalError("Oversized item array accepted")
            } catch ExtensionAPI.Failure.result(let path) {
                expect(path == "items", "Reject oversized arrays before decoding their elements")
            }
            let validText = Data(#"{"status":"success","items":[{"type":"text","text":"ok"}]}"#.utf8)
            expect((try? decode(validText, output: [.file])) == nil, "Enforce output contract")
            expect((try? decode(Data(count: ExtensionAPI.limit + 1), output: [.text])) == nil,
                   "Reject oversized output")
        }
        print("Passed \(checks) extension checks")
    }
}
