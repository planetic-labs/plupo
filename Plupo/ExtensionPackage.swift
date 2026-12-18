import Foundation
import CryptoKit

extension ExtensionAPI {
    struct Package {
        let manifest: Manifest
        let executable: URL
        let fingerprint: Data

        init(_ root: URL) throws {
            let info = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard root.pathExtension.lowercased() == "plupoextension", info.isDirectory == true,
                  info.isSymbolicLink == false else { throw Failure.invalid }
            let json = root.appendingPathComponent("manifest.json")
            guard Self.regular(json), let data = PlupoTemporaryFiles.readImportData(json, limit: 65536) else {
                throw Failure.manifest("manifest.json")
            }
            let spec: Manifest
            do { spec = try JSONDecoder().decode(Manifest.self, from: data) }
            catch let error as DecodingError { throw Failure.manifest(fieldPath(error)) }
            guard (spec.apiVersion ?? 1) == 1 else { throw Failure.manifest("apiVersion") }
            try Self.checkKeys(data)
            do { try ExtensionSettings.Field.validate(spec.settings ?? []) }
            catch { throw Failure.manifest("settings") }
            if let actions = spec.actions {
                guard spec.parameters == nil, (1...32).contains(actions.count),
                      Set(actions.map(\.id)).count == actions.count else { throw Failure.manifest("actions") }
                for (i, action) in actions.enumerated() {
                    let path = "actions.\(i)."
                    guard action.id.range(of: #"\A[A-Za-z][A-Za-z0-9_-]{0,63}\z"#, options: .regularExpression) != nil
                    else { throw Failure.manifest(path + "id") }
                    guard !action.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                          action.name.unicodeScalars.count <= 256 else { throw Failure.manifest(path + "name") }
                    let rules = spec.rules(for: action)
                    try Self.validateIO(rules.input, rules.output, prefix: path)
                    if let timeout = action.timeout, !(1...3600).contains(timeout) { throw Failure.manifest(path + "timeout") }
                    do { try ExtensionSettings.Field.validate(action.parameters ?? []) }
                    catch { throw Failure.manifest(path + "parameters") }
                }
            }
            do { try ExtensionSettings.Field.validate(spec.parameters ?? []) }
            catch { throw Failure.manifest("parameters") }
            try Self.validateTranslations(spec)
            for (key, value) in [("homepage", spec.homepage), ("repository", spec.repository)] {
                if let value {
                    guard let url = URL(string: value, encodingInvalidCharacters: false),
                          ShelfItem.isWebLink(url), let host = url.host, !host.isEmpty,
                          url.user == nil, url.password == nil else { throw Failure.manifest(key) }
                }
            }
            if let license = spec.license, license.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw Failure.manifest("license")
            }
            do { try validateMinimum(spec.minimumAppVersion) }
            catch { throw Failure.manifest("requires.plupo") }
            guard spec.id.range(of: #"\A[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+\z"#, options: .regularExpression) != nil
            else { throw Failure.manifest("id") }
            guard !spec.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Failure.manifest("name") }
            do { try validateMinimum(spec.version) }
            catch { throw Failure.manifest("version") }
            try Self.validateIO(spec.input, spec.output, prefix: "")
            guard (1...3600).contains(spec.execution.timeout ?? 30) else { throw Failure.manifest("execution.timeout") }
            guard spec.entrypoint.range(of: #"\A[a-zA-Z0-9_-][a-zA-Z0-9_.-]*\.(sh|bash|zsh|py|rb)\z"#, options: .regularExpression) != nil
            else { throw Failure.manifest("execution.entrypoint") }
            let script = root.appendingPathComponent(spec.entrypoint)
            // App Sandbox can deny X_OK in the staging directory even for a 0700 script.
            // Validate the package mode here. NSUserUnixTask enforces access at launch.
            guard Self.regular(script) else { throw Failure.manifest("execution.entrypoint") }
            guard let mode = try FileManager.default.attributesOfItem(atPath: script.path)[.posixPermissions] as? NSNumber,
                  mode.intValue & 0o111 != 0 else { throw Failure.permissions }
            guard let bytes = PlupoTemporaryFiles.readImportData(script, limit: 1_048_576) else { throw Failure.size }
            fingerprint = Data(SHA256.hash(data: Data(SHA256.hash(data: data)) + bytes))
            guard bytes.starts(with: "#!".utf8) else { throw Failure.manifest("execution.entrypoint (#!)") }
            manifest = spec
            executable = script
        }

        private static func validateIO(_ input: Selection, _ output: Output, prefix: String) throws {
            guard !input.types.isEmpty, Set(input.types).count == input.types.count else { throw Failure.manifest(prefix + "input.types") }
            guard (1...maxItems).contains(input.minItems ?? 1) else { throw Failure.manifest(prefix + "input.minItems") }
            guard ((input.minItems ?? 1)...maxItems).contains(input.maxItems ?? maxItems) else { throw Failure.manifest(prefix + "input.maxItems") }
            guard Set(output.types).count == output.types.count else { throw Failure.manifest(prefix + "output.types") }
            guard !output.types.isEmpty || output.destination == nil || output.destination == .discard
            else { throw Failure.manifest(prefix + "output.destination") }
        }

        private static func validateTranslations(_ spec: Manifest) throws {
            func valid(_ value: String?, _ limit: Int) -> Bool {
                guard let value else { return true }
                return value.unicodeScalars.count <= limit && !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            func validate(_ labels: [String: Translation.Field]?, _ definitions: [ExtensionSettings.Field]?, _ path: String) throws {
                let fields = Dictionary(uniqueKeysWithValues: (definitions ?? []).map { ($0.key, $0) })
                for (key, translation) in labels ?? [:] {
                    guard let field = fields[key], valid(translation.label, 128),
                          valid(translation.description, 512), valid(translation.placeholder, 128),
                          translation.placeholder == nil || [.string, .number, .password, .multiline].contains(field.type),
                          translation.options == nil || field.type == .select,
                          (translation.options ?? [:]).allSatisfy({ field.options?.contains($0.key) == true && valid($0.value, 256) })
                    else { throw Failure.manifest(path + "." + key) }
                }
            }
            var seen = Set<String>()
            for (tag, text) in spec.localizations ?? [:] {
                let path = "localizations." + tag
                guard tag.range(of: #"\A[a-zA-Z]{2,3}(?:-[a-zA-Z]{4})?(?:-(?:[A-Za-z]{2}|[0-9]{3}))?\z"#,
                                options: .regularExpression) != nil, seen.insert(tag.lowercased()).inserted,
                      valid(text.name, 256), valid(text.description, 512) else { throw Failure.manifest(path) }
                try validate(text.settings, spec.settings, path + ".settings")
                try validate(text.parameters, spec.parameters, path + ".parameters")
                for (key, override) in text.actions ?? [:] {
                    guard let action = spec.actions?.first(where: { $0.id == key }),
                          valid(override.name, 256), valid(override.description, 512)
                    else { throw Failure.manifest(path + ".actions." + key) }
                    try validate(override.parameters, action.parameters, path + ".actions." + key + ".parameters")
                }
            }
        }

        // JSONDecoder otherwise silently ignores misspelled optional settings.
        private static func checkKeys(_ data: Data) throws {
            guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Failure.invalid }
            func check(_ object: Any?, _ keys: Set<String>, _ prefix: String = "") throws {
                guard let fields = object as? [String: Any] else { return }
                for (key, value) in fields where !keys.contains(key) || value is NSNull {
                    throw Failure.manifest(prefix + key)
                }
            }
            try check(root, ["$schema", "apiVersion", "id", "name", "version", "description", "author", "icon",
                             "homepage", "repository", "license", "requires", "execution", "input", "output",
                             "settings", "localizations", "actions", "parameters"])
            for (tag, text) in root["localizations"] as? [String: [String: Any]] ?? [:] {
                let path = "localizations." + tag + "."
                func labels(_ object: Any?, _ prefix: String) throws {
                    for (key, field) in object as? [String: Any] ?? [:] {
                        try check(field, ["label", "description", "placeholder", "options"], prefix + key + ".")
                    }
                }
                try check(text, ["name", "description", "settings", "actions", "parameters"], path)
                try labels(text["settings"], path + "settings.")
                try labels(text["parameters"], path + "parameters.")
                for (key, action) in text["actions"] as? [String: [String: Any]] ?? [:] {
                    try check(action, ["name", "description", "parameters"], path + "actions." + key + ".")
                    try labels(action["parameters"], path + "actions." + key + ".parameters.")
                }
            }
            if let schema = root["$schema"], !(schema is String) { throw Failure.manifest("$schema") }
            try check(root["requires"], ["plupo"], "requires.")
            try check(root["execution"], ["entrypoint", "timeout"], "execution.")
            try check(root["input"], ["types", "minItems", "maxItems"], "input.")
            try check(root["output"], ["types", "destination"], "output.")
            func fields(_ list: Any?, _ path: String) throws {
                for (index, field) in (list as? [Any] ?? []).enumerated() {
                    try check(field, ["key", "label", "type", "required", "options", "default",
                                      "min", "max", "placeholder", "description"], path + ".\(index).")
                }
            }
            try fields(root["settings"], "settings")
            try fields(root["parameters"], "parameters")
            for (index, action) in (root["actions"] as? [[String: Any]] ?? []).enumerated() {
                let path = "actions.\(index)."
                try check(action, ["id", "name", "description", "icon", "input", "output", "parameters", "timeout"], path)
                try check(action["input"], ["types", "minItems", "maxItems"], path + "input.")
                try check(action["output"], ["types", "destination"], path + "output.")
                try fields(action["parameters"], path + "parameters")
            }
        }

        private static func regular(_ url: URL) -> Bool {
            let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            return info?.isRegularFile == true && info?.isSymbolicLink == false
        }
    }

    nonisolated static let defaultDataRoot = URL.applicationSupportDirectory.appendingPathComponent("Plupo/Extension Data")

    static func dataURL(for id: String, in root: URL) -> URL {
        // Keep case-sensitive IDs distinct even on case-insensitive volumes.
        let key = SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
        return root.appendingPathComponent(key, isDirectory: true)
    }

    static func dataDirectory(for id: String, in root: URL) throws -> URL {
        let folder = dataURL(for: id, in: root)
        let files = FileManager.default
        try files.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for url in [root, folder] {
            if url == folder && mkdir(url.path, 0o700) != 0 && errno != EEXIST { throw CocoaError(.fileWriteUnknown) }
            let info = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard info.isDirectory == true, info.isSymbolicLink != true else { throw Failure.invalid }
        }
        return folder
    }
}
