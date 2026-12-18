import Foundation

// Local development only. Validation never launches the entrypoint.
@main
struct TestExtension {
    @MainActor static func main() async {
        do { try await check() }
        catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }

    @MainActor static func check() async throws {
        var args = CommandLine.arguments.dropFirst()
        guard let version = args.popFirst(), let path = args.popFirst() else { throw CocoaError(.fileReadInvalidFileName) }
        let package = try ExtensionAPI.Package(URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL)
        let spec = package.manifest
        print("Validated \(spec.id) \(spec.version)")
        for command in spec.commands() {
            let rules = spec.rules(for: command)
            let output = rules.output
            let destination = rules.destination()
            print("\(command.id) · \(output.types.map(\.rawValue).joined(separator: ", ")) → \(destination.rawValue) · \(rules.timeout)s")
        }
        guard !args.isEmpty else {
            try ExtensionAPI.checkInterpreter(package.executable)
            return
        }
        guard args.popFirst() == "--run", !args.isEmpty else { throw CocoaError(.fileReadUnsupportedScheme) }
        var items: [ShelfItem] = []
        while let arg = args.popFirst() {
            switch arg {
            case "--text":
                guard let value = args.popFirst() else { throw CocoaError(.fileReadUnsupportedScheme) }
                items.append(ShelfItem(content: .text(value)))
            case "--link":
                guard let value = args.popFirst(), let url = URL(string: value), ShelfItem.isWebLink(url) else {
                    throw CocoaError(.fileReadUnsupportedScheme)
                }
                items.append(ShelfItem(content: .link(url, title: nil)))
            default:
                let url = URL(fileURLWithPath: arg).standardizedFileURL
                guard FileManager.default.fileExists(atPath: url.path) else { throw CocoaError(.fileReadNoSuchFile) }
                items.append(ShelfItem(content: .file(url)))
            }
        }
        let suite = "Plupo.ExtensionTest." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var secrets = [String: String]()
        let vault = ExtensionSettings.Vault(read: { _ in secrets }, write: { _, values in secrets = values })
        if let file = ProcessInfo.processInfo.environment["PLUPO_TEST_SETTINGS"] {
            let edits = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: URL(fileURLWithPath: file)))
            let profile = ExtensionAPI.Profile(id: "default", name: spec.displayName, destination: spec.destination)
            try ExtensionSettings.Store(id: profile.storageID(for: spec.id), defaults: defaults, vault: vault).save(spec.fields, edits: edits)
        }
        let context = ActionContext(id: UUID(), report: { fraction, message in
            print(fraction.map { "\(Int($0 * 100))%" } ?? "…", message ?? "")
        }, copied: {})
        let environment = ProcessInfo.processInfo.environment
        let actionID = environment["PLUPO_TEST_ACTION"] ?? "default"
        var parameters = [String: String]()
        if let file = environment["PLUPO_TEST_PARAMETERS"] {
            parameters = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: URL(fileURLWithPath: file)))
        }
        let cards = try await ExtensionAPI.run(package, items: items, actionID: actionID, parameters: parameters, context: context,
            dataRoot: FileManager.default.temporaryDirectory.appendingPathComponent("data"),
            defaults: defaults, vault: vault, hostVersion: ProcessInfo.processInfo.environment["PLUPO_TEST_VERSION"] ?? version)
        print("Validated \(cards.count) result(s)")
        for card in cards { print(card.title) }
    }
}
