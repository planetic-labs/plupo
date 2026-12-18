import Foundation

enum ExtensionAPI {
    static let maxItems = 100
    static let limit = 1_048_576

    nonisolated static let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"

    static func validateMinimum(_ minimum: String?) throws {
        if let minimum, minimum.range(of: #"\A(?:0|[1-9][0-9]{0,7})(?:\.(?:0|[1-9][0-9]{0,7})){2}\z"#, options: .regularExpression) == nil {
            throw Failure.invalid
        }
    }

    static func requirement(_ minimum: String?, current: String = appVersion) -> Failure? {
        guard let minimum, current.compare(minimum, options: .numeric) == .orderedAscending else { return nil }
        return .upgrade(minimum)
    }

    enum Filter: String, Decodable { case file, folder, image, text, link, pdf }

    enum Destination: String, Codable { case shelf, clipboard, discard }
    enum Source: String, Encodable { case shelf, quickAction }
    struct Requirements: Decodable, Equatable { let plupo: String }
    struct Execution: Decodable, Equatable {
        let entrypoint: String
        let timeout: Int?
    }
    struct Selection: Decodable, Equatable {
        let types: [Filter]
        let minItems, maxItems: Int?
        func allows(_ count: Int) -> Bool {
            count >= (minItems ?? 1) && count <= (maxItems ?? ExtensionAPI.maxItems)
        }
    }
    struct Output: Decodable, Equatable {
        let types: [Reply.Item.Kind]
        let destination: Destination?
    }

    static var language: String {
        (Locale.preferredLanguages.first ?? "en").replacingOccurrences(of: "_", with: "-")
    }

    struct Translation: Decodable, Equatable {
        struct Field: Decodable, Equatable {
            let label, description, placeholder: String?
            let options: [String: String]?
        }
        let name, description: String?
        struct Action: Decodable, Equatable {
            let name, description: String?
            let parameters: [String: Field]?
        }
        let settings, parameters: [String: Field]?
        let actions: [String: Action]?
    }

    // Apply each layer separately so an incomplete regional translation inherits the base language.
    static func translations(_ table: [String: Translation]?, language: String) -> [Translation] {
        guard let table, !table.isEmpty else { return [] }
        var parts = language.replacingOccurrences(of: "_", with: "-").split(separator: "-")
        var matches: [Translation] = []
        while !parts.isEmpty {
            let key = parts.joined(separator: "-")
            if let match = table.first(where: { $0.key.caseInsensitiveCompare(key) == .orderedSame }) {
                matches.append(match.value)
            }
            parts.removeLast()
        }
        return matches
    }

    struct Action: Decodable, Equatable, Identifiable {
        struct InputOverride: Decodable, Equatable {
            let types: [Filter]?
            let minItems, maxItems: Int?
        }
        struct OutputOverride: Decodable, Equatable {
            let types: [Reply.Item.Kind]?
            let destination: Destination?
        }
        let id: String
        var name: String
        var description: String?
        let icon: String?
        let input: InputOverride?
        let output: OutputOverride?
        let timeout: Int?
        var parameters: [ExtensionSettings.Field]?
    }

    struct Manifest: Decodable, Equatable {
        let apiVersion: Int?
        let id, name, version: String
        let execution: Execution
        let requires: Requirements?
        var entrypoint: String { execution.entrypoint }
        let author, description, icon: String?
        let homepage, repository, license: String?
        let input: Selection
        let output: Output
        struct Rules {
            let input: Selection
            let output: Output
            let timeout: Int

            func destination(preference: Destination? = nil) -> Destination {
                output.types.isEmpty ? .discard : preference ?? output.destination ?? .shelf
            }
        }

        func rules(for action: Action?) -> Rules {
            let selection = Selection(types: action?.input?.types ?? input.types,
                                      minItems: action?.input?.minItems ?? input.minItems,
                                      maxItems: action?.input?.maxItems ?? input.maxItems)
            let types = action?.output?.types ?? output.types
            // An empty output has no destination to inherit in either direction.
            let inherited = types.isEmpty || output.types.isEmpty ? nil : output.destination
            let result = Output(types: types, destination: action?.output?.destination ?? inherited)
            return Rules(input: selection, output: result, timeout: action?.timeout ?? execution.timeout ?? 30)
        }

        var destination: Destination { rules(for: nil).destination() }
        var minimumAppVersion: String? { requires?.plupo }
        let settings, parameters: [ExtensionSettings.Field]?
        let actions: [Action]?
        let localizations: [String: Translation]?
        var displayName: String { translations(localizations, language: language).compactMap(\.name).first ?? name }
        var displayDescription: String? { translations(localizations, language: language).compactMap(\.description).first ?? description }
        var fields: [ExtensionSettings.Field] { localizedFields(for: language) }

        func localizedFields(for language: String) -> [ExtensionSettings.Field] {
            localized(settings, layers: translations(localizations, language: language).compactMap(\.settings))
        }

        func commands(for language: String = ExtensionAPI.language) -> [Action] {
            let layers = translations(localizations, language: language)
            let single = Action(id: "default", name: displayName, description: displayDescription,
                                icon: icon, input: nil, output: nil, timeout: nil, parameters: parameters)
            return (actions ?? [single]).map { original in
                var command = original
                let overrides = layers.compactMap { $0.actions?[original.id] }
                command.name = overrides.compactMap(\.name).first ?? original.name
                command.description = overrides.compactMap(\.description).first ?? original.description
                command.parameters = localized(original.parameters, layers: actions == nil
                    ? layers.compactMap(\.parameters) : overrides.compactMap(\.parameters))
                return command
            }
        }

        private func localized(_ fields: [ExtensionSettings.Field]?,
                               layers: [[String: Translation.Field]]) -> [ExtensionSettings.Field] {
            var result = fields ?? []
            for layer in layers.reversed() {
                for index in result.indices {
                    guard let text = layer[result[index].key] else { continue }
                    if let label = text.label { result[index].label = label }
                    if let hint = text.description { result[index].description = hint }
                    if let prompt = text.placeholder { result[index].placeholder = prompt }
                    result[index].optionLabels.merge(text.options ?? [:]) { _, new in new }
                }
            }
            return result
        }

    }

    static func fieldPath(_ error: DecodingError) -> String {
        let keys: [CodingKey]
        switch error {
        case .keyNotFound(let key, let context): keys = context.codingPath + [key]
        case .typeMismatch(_, let context), .valueNotFound(_, let context), .dataCorrupted(let context):
            keys = context.codingPath
        @unknown default: keys = []
        }
        return keys.isEmpty ? "JSON" : keys.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".")
    }

    enum Failure: LocalizedError, ActionRetryPolicy {
        case manifest(String), result(String), size, interpreter(String), launch
        case invalid, permissions, response, timeout, clipboard, upgrade(String), reported(String, code: String?, retryable: Bool)
        var allowsRetry: Bool {
            if case .timeout = self { return false }
            if case .reported(_, _, let retryable) = self { return retryable }
            return true
        }
        var errorDescription: String? {
            switch self {
            case .manifest(let field): String(localized: "extensions.api.manifestField", defaultValue: "Check “\(field)” in manifest.json.")
            case .result(let field): String(localized: "extensions.api.resultField", defaultValue: "Check “\(field)” in the extension’s JSON response.")
            case .size: String(localized: "extensions.api.size", defaultValue: "The extension request or response exceeds 1 MiB.")
            case .upgrade(let version): String(localized: "extensions.api.upgrade", defaultValue: "Requires Plupo \(version) or later.")
            case .interpreter(let name):
                String(localized: "extensions.api.interpreter", defaultValue: "Could not find an executable interpreter for this extension. Check “\(name)” and its path.")
            case .launch:
                String(localized: "extensions.api.launch", defaultValue: "The extension could not start or exited with an error. Check its interpreter and required libraries.")
            case .permissions: String(localized: "extensions.api.permissions", defaultValue: "The extension script is missing execute permission.")
            case .invalid: String(localized: "extensions.api.invalid", defaultValue: "Check manifest.json and the executable script in the extension folder.")
            case .response: String(localized: "extensions.api.response", defaultValue: "The extension returned an invalid result.")
            case .timeout: String(localized: "extensions.api.timeout", defaultValue: "The extension timed out. The script may still be running.")
            case .clipboard: String(localized: "extensions.output.error", defaultValue: "Could not copy the extension results to the clipboard.")
            case .reported(let message, let code, _): code.map { "[\($0)] " + message } ?? message
            }
        }
    }

    struct Context: Encodable {
        let appVersion: String
        let locale = Locale.current.identifier
        let language = ExtensionAPI.language
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "x86_64"
        #endif
        let systemVersion: String

        init(appVersion: String) {
            self.appVersion = appVersion
            let os = ProcessInfo.processInfo.operatingSystemVersion
            systemVersion = "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        }
    }

    struct Profile: Encodable {
        let id, name: String
        let destination: Destination

        func storageID(for extensionID: String) -> String {
            "installed:" + extensionID + ":" + id
        }
    }

    struct Input: Encodable {
        let profile: Profile
        struct Operation: Encodable {
            let id: UUID
            let source: Source
            let actionId: String
        }
        struct PackageInfo: Encodable { let id, version: String }
        struct Paths: Encodable { let `extension`, data, temp, running: String }
        let operation: Operation
        let `extension`: PackageInfo
        let environment: Context
        let paths: Paths
        let settings, parameters: [String: ExtensionSettings.Value]
        let items: [Item]
        struct Item: Encodable {
            enum Kind: String, Encodable { case file, folder, image, text, link }
            let type: Kind
            let path: String
            let id: UUID
            let name, contentType: String
            let isTemporary: Bool
            let text, url: String?
            let sizeBytes: Int64?
        }
    }

    struct Reply: Decodable {
        enum Status: String, Decodable { case progress, success, error }
        let status: Status
        let progress: Double?
        let message, code: String?
        let retryable: Bool?
        let items: [Item]?
        struct Item: Decodable {
            enum Kind: String, Decodable { case text, file, link }
            let type: Kind
            let text, path, url, title: String?
        }
    }

    // One decoder for every line, including a final line without a trailing LF.
    struct ResponseStream {
        private var pending = Data()
        private var received = 0
        private var final: Reply?

        mutating func append(_ bytes: Data, context: ActionContext? = nil) throws {
            received += bytes.count
            guard received <= limit else { throw Failure.size }
            var start = bytes.startIndex
            for index in bytes.indices where bytes[index] == 10 {
                pending.append(bytes[start..<index])
                try consume(context)
                start = bytes.index(after: index)
            }
            pending.append(bytes[start...])
        }

        private mutating func consume(_ context: ActionContext?) throws {
            defer { pending.removeAll(keepingCapacity: true) }
            guard !pending.allSatisfy({ $0 == 32 || $0 == 13 || $0 == 9 }) else { return }
            guard final == nil else { throw Failure.response }
            let event: Reply
            do { event = try JSONDecoder().decode(Reply.self, from: pending) }
            catch let error as DecodingError { throw Failure.result(fieldPath(error)) }
            guard let object = try JSONSerialization.jsonObject(with: pending) as? [String: Any] else { throw Failure.response }
            func check(_ fields: [String: Any], _ allowed: Set<String>, prefix: String = "") throws {
                for (key, value) in fields where !allowed.contains(key) || value is NSNull {
                    throw Failure.result(prefix + key)
                }
            }
            switch event.status {
            case .error: try check(object, ["status", "code", "message", "retryable"])
            case .progress: try check(object, ["status", "progress", "message"])
            case .success:
                try check(object, ["status", "items"])
                if let items = object["items"] as? [[String: Any]], let decoded = event.items {
                    guard items.count <= maxItems else { throw Failure.result("items") }
                    for (index, item) in items.enumerated() {
                        let keys: Set<String> = switch decoded[index].type {
                        case .text: ["type", "text"]
                        case .file: ["type", "path"]
                        case .link: ["type", "url", "title"]
                        }
                        try check(item, keys, prefix: "items[\(index)].")
                    }
                }
            }
            switch event.status {
            case .progress:
                if let value = event.progress, !(0...1).contains(value) { throw Failure.result("progress") }
                context?.report(event.progress, event.message.map { String($0.prefix(160)) })
            case .success, .error:
                final = event
            }
        }

        mutating func finish(context: ActionContext? = nil) throws -> Reply {
            try consume(context)
            guard let final else { throw Failure.response }
            return final
        }
    }
}
