import Foundation
import Security

enum ExtensionSettings {
    enum Kind: String, Codable {
        case string, password, number, boolean, select, directory, file, multiline
    }

    enum Value: Codable, Equatable {
        case text(String), number(Double), flag(Bool)

        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let value = try? c.decode(Bool.self) { self = .flag(value) }
            else if let value = try? c.decode(Double.self) { self = .number(value) }
            else { self = .text(try c.decode(String.self)) }
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.singleValueContainer()
            switch self {
            case .text(let s): try c.encode(s)
            case .number(let n): try c.encode(n)
            case .flag(let b): try c.encode(b)
            }
        }

        var raw: String {
            switch self {
            case .text(let s): s
            case .number(let n): String(n)
            case .flag(let b): String(b)
            }
        }
    }

    enum Failure: LocalizedError {
        case field(String), keychain, review
        var errorDescription: String? {
            switch self {
            case .field(let label):
                String(localized: "extensions.fields.invalid", defaultValue: "Check “\(label)” in the extension’s settings.")
            case .keychain:
                String(localized: "extensions.fields.keychain", defaultValue: "Plupo could not access the extension’s secrets in Keychain.")
            case .review:
                String(localized: "extensions.fields.review", defaultValue: "Review and save the extension’s settings before sharing saved secrets again.")
            }
        }
    }

    struct Field: Decodable, Equatable, Identifiable {
        let key, label: String
        let type: Kind
        let required: Bool?
        let options: [String]?
        let preset: Value?
        enum CodingKeys: String, CodingKey { case key, label, type, required, options, preset = "default" }
        var id: String { key }
        var storageKey: String { type.rawValue + "." + key }
        var initial: String { preset?.raw ?? (type == .boolean ? "false" : "") }

        static func validate(_ fields: [Field]) throws {
            guard fields.count <= 32, Set(fields.map(\.key)).count == fields.count else { throw ExtensionAPI.Failure.invalid }
            for field in fields {
                guard field.key.range(of: #"\A[A-Za-z][A-Za-z0-9_]{0,63}\z"#, options: .regularExpression) != nil,
                      !field.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      field.label.count <= 128 else { throw ExtensionAPI.Failure.invalid }
                if field.type == .select {
                    guard let options = field.options, (1...100).contains(options.count),
                          Set(options).count == options.count,
                          options.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.count <= 256 })
                    else { throw ExtensionAPI.Failure.invalid }
                } else if field.options != nil { throw ExtensionAPI.Failure.invalid }
                if let value = field.preset {
                    switch (field.type, value) {
                    case (.boolean, .flag), (.number, .number), (.string, .text), (.multiline, .text): break
                    case (.select, .text(let s)) where field.options?.contains(s) == true: break
                    default: throw ExtensionAPI.Failure.invalid
                    }
                }
            }
        }

        func parse(_ raw: String) throws -> Value? {
            if raw.isEmpty {
                if required == true || type == .boolean { throw Failure.field(label) }
                return nil
            }
            switch type {
            case .number:
                guard let n = Double(raw), n.isFinite else { throw Failure.field(label) }
                return .number(n)
            case .boolean:
                guard let b = Bool(raw) else { throw Failure.field(label) }
                return .flag(b)
            case .select:
                guard options?.contains(raw) == true else { throw Failure.field(label) }
            case .directory, .file:
                guard raw.hasPrefix("/"), !raw.contains("\0") else { throw Failure.field(label) }
            default:
                if required == true && raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw Failure.field(label) }
            }
            return .text(raw)
        }
    }

    struct Vault {
        var read: (String) throws -> [String: String]
        var write: (String, [String: String]) throws -> Void

        private static func query(_ id: String) -> [String: Any] {
            [kSecClass as String: kSecClassGenericPassword,
             kSecAttrService as String: "org.plupo.Plupo.extension.settings.v1",
             kSecAttrAccount as String: id]
        }

        static let system = Vault(read: { id in
            var request = query(id)
            request[kSecReturnData as String] = true
            var result: CFTypeRef?
            guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
                  let data = result as? Data,
                  let values = try? JSONDecoder().decode([String: String].self, from: data)
            else { throw Failure.keychain }
            return values
        }, write: { id, secrets in
            var request = query(id)
            if secrets.isEmpty {
                let status = SecItemDelete(request as CFDictionary)
                guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.keychain }
                return
            }
            let data = try JSONEncoder().encode(secrets)
            let status = SecItemUpdate(request as CFDictionary, [kSecValueData as String: data] as CFDictionary)
            if status == errSecItemNotFound {
                request[kSecValueData as String] = data
                guard SecItemAdd(request as CFDictionary, nil) == errSecSuccess else { throw Failure.keychain }
            } else if status != errSecSuccess { throw Failure.keychain }
        })
    }

    struct Store {
        let id: String
        var defaults: UserDefaults = .standard
        var vault: Vault = .system
        private var prefix: String { "extensionFields.v1." + id + ":" }
        private var values: [String: String] { defaults.dictionary(forKey: prefix + "values") as? [String: String] ?? [:] }
        private var hasSecrets: Bool { defaults.bool(forKey: prefix + "secrets") }
        var hasData: Bool { hasSecrets || !values.isEmpty }

        func draft(_ fields: [Field]) throws -> [String: String] {
            let saved = values
            let secrets = hasSecrets && fields.contains(where: { $0.type == .password }) ? try vault.read(id) : [:]
            var result = [String: String]()
            for field in fields {
                let stored = field.type == .password ? secrets[field.key] : saved[field.storageKey]
                if field.type == .select, let stored, field.options?.contains(stored) != true {
                    result[field.key] = field.initial
                } else { result[field.key] = stored ?? field.initial }
            }
            return result
        }

        func input(_ fields: [Field]) throws -> [String: Value] {
            if hasSecrets && defaults.bool(forKey: prefix + "review") && fields.contains(where: { $0.type == .password }) {
                throw Failure.review
            }
            let edits = try draft(fields)
            var result = [String: Value]()
            for field in fields { result[field.key] = try field.parse(edits[field.key] ?? field.initial) }
            return result
        }

        func save(_ fields: [Field], edits: [String: String]) throws {
            var saved = [String: String]()
            var secrets = [String: String]()
            for field in fields {
                let raw = edits[field.key] ?? field.initial
                _ = try field.parse(raw)
                if field.type == .password {
                    if !raw.isEmpty { secrets[field.key] = raw }
                } else if raw != field.initial { saved[field.storageKey] = raw }
            }
            if hasSecrets || !secrets.isEmpty { try vault.write(id, secrets) }
            defaults.set(!secrets.isEmpty, forKey: prefix + "secrets")
            defaults.set(saved, forKey: prefix + "values")
            defaults.removeObject(forKey: prefix + "review")
        }

        func remove(keepingData: Bool) throws {
            if keepingData {
                if hasSecrets { defaults.set(true, forKey: prefix + "review") }
                return
            }
            if hasSecrets { try vault.write(id, [:]) }
            for suffix in ["values", "secrets", "review"] { defaults.removeObject(forKey: prefix + suffix) }
        }
    }
}
