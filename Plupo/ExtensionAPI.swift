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

    enum Reply {
        case success([Item]?)
        case error(message: String, code: String?, retryable: Bool)

        enum Item: Decodable {
            enum Kind: String, Decodable { case text, file, link }
            case text(String)
            case file(String)
            case link(String, title: String?)

            var type: Kind {
                switch self {
                case .text: .text
                case .file: .file
                case .link: .link
                }
            }

            init(from decoder: Decoder) throws {
                let fields = try Fields(decoder)
                switch try fields.read("type", as: Kind.self) {
                case .text:
                    try fields.check(["type", "text"])
                    self = .text(try fields.read("text"))
                case .file:
                    try fields.check(["type", "path"])
                    self = .file(try fields.read("path"))
                case .link:
                    try fields.check(["type", "url", "title"])
                    self = .link(try fields.read("url"), title: try fields.optional("title"))
                }
            }
        }
    }

    // Dynamic keys keep unknown fields visible. Only omitted fields are optional.
    private struct Fields {
        struct Key: CodingKey {
            let stringValue: String
            var intValue: Int? { nil }
            init(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { nil }
        }
        let values: KeyedDecodingContainer<Key>
        let prefix: String

        init(_ decoder: Decoder) throws {
            values = try decoder.container(keyedBy: Key.self)
            prefix = decoder.codingPath.last?.intValue.map { "items[\($0)]." } ?? ""
        }

        func check(_ allowed: Set<String>) throws {
            for key in values.allKeys where !allowed.contains(key.stringValue) {
                throw Failure.result(prefix + key.stringValue)
            }
        }

        func read<T: Decodable>(_ name: String, as: T.Type = T.self) throws -> T {
            do { return try values.decode(T.self, forKey: Key(stringValue: name)) }
            catch is DecodingError { throw Failure.result(prefix + name) }
        }

        func optional<T: Decodable>(_ name: String) throws -> T? {
            guard values.contains(Key(stringValue: name)) else { return nil }
            return try read(name, as: T.self)
        }
    }

    private enum Event: Decodable {
        case progress(Double?, String?)
        case final(Reply)

        init(from decoder: Decoder) throws {
            let fields = try Fields(decoder)
            switch try fields.read("status", as: String.self) {
            case "progress":
                try fields.check(["status", "progress", "message"])
                let fraction: Double? = try fields.optional("progress")
                if let fraction, !(0...1).contains(fraction) { throw Failure.result("progress") }
                self = .progress(fraction, try fields.optional("message"))
            case "error":
                try fields.check(["status", "code", "message", "retryable"])
                let message: String = try fields.read("message")
                guard !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                else { throw Failure.result("message") }
                let code: String? = try fields.optional("code")
                if let code, code.range(of: #"\A[A-Za-z0-9_.-]{1,64}\z"#, options: .regularExpression) == nil {
                    throw Failure.result("code")
                }
                self = .final(.error(message: String(message.prefix(512)), code: code,
                                     retryable: try fields.optional("retryable") ?? true))
            case "success":
                try fields.check(["status", "items"])
                let key = Fields.Key(stringValue: "items")
                guard fields.values.contains(key) else {
                    self = .final(.success(nil))
                    return
                }
                var array = try fields.values.nestedUnkeyedContainer(forKey: key)
                guard (array.count ?? 0) <= maxItems else { throw Failure.result("items") }
                var items: [Reply.Item] = []
                while !array.isAtEnd {
                    guard items.count < maxItems else { throw Failure.result("items") }
                    items.append(try array.decode(Reply.Item.self))
                }
                self = .final(.success(items))
            default: throw Failure.result("status")
            }
        }
    }

    // One decoder for every line, including a final line without a trailing LF.
    struct ResponseStream {
        private let decoder = JSONDecoder()
        private var pending = Data()
        private var received = 0
        private var final: Reply?

        mutating func append(_ bytes: Data, context: ActionContext? = nil) throws {
            guard bytes.count <= limit - received else { throw Failure.size }
            received += bytes.count
            var start = bytes.startIndex
            while let index = bytes[start...].firstIndex(of: 10) {
                if start < index { pending.append(bytes[start..<index]) }
                try consume(context)
                start = bytes.index(after: index)
            }
            if start < bytes.endIndex { pending.append(bytes[start...]) }
        }

        private mutating func consume(_ context: ActionContext?) throws {
            defer { pending.removeAll(keepingCapacity: true) }
            guard !pending.allSatisfy({ $0 == 32 || $0 == 13 || $0 == 9 }) else { return }
            guard final == nil else { throw Failure.response }
            let event: Event
            do { event = try decoder.decode(Event.self, from: pending) }
            catch let error as DecodingError { throw Failure.result(fieldPath(error)) }
            switch event {
            case .progress(let value, let message):
                context?.report(value, message.map { String($0.prefix(160)) })
            case .final(let reply):
                final = reply
            }
        }

        mutating func finish(context: ActionContext? = nil) throws -> Reply {
            try consume(context)
            guard let final else { throw Failure.response }
            return final
        }
    }
}
