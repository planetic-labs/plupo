import Foundation
import CryptoKit

enum ExtensionCatalog {
    private static let base = URL(string: "https://planetic-labs.github.io/plupo-extensions/")!
    private static let key = Data(base64Encoded: "5X2vPM7c41/dqmWzNsDULdOLHem17rmyyvISY6rrHhk=")!
    private static let cache = URL.cachesDirectory.appendingPathComponent("PlupoCatalog-2.signed")

    struct Entry: Decodable, Identifiable {
        let id, name, description, author, version, icon, entrypoint, sha256: String
        let downloadURL: URL
        var minimumAppVersion: String? = nil
        var homepage: String? = nil
        var repository: String? = nil
        var license: String? = nil
        var localizations: [String: ExtensionAPI.Translation]? = nil
        var displayName: String {
            ExtensionAPI.translations(localizations, language: ExtensionAPI.language).compactMap(\.name).first ?? name
        }
        var displayDescription: String {
            ExtensionAPI.translations(localizations, language: ExtensionAPI.language).compactMap(\.description).first ?? description
        }

        func newer(than version: String) -> Bool {
            guard version.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil else { return false }
            return self.version.compare(version, options: .numeric) == .orderedDescending
        }
    }

    private struct List: Decodable {
        let catalogVersion: Int
        let extensions: [Entry]
    }

    enum Failure: LocalizedError {
        case invalid, download, mismatch, missing
        var errorDescription: String? {
            switch self {
            case .invalid: String(localized: "catalog.invalid", defaultValue: "Could not verify the extension catalog. Try refreshing it.")
            case .missing: String(localized: "catalog.missing", defaultValue: "This extension version is no longer available. Check Browse for available versions.")
            case .download: String(localized: "catalog.download", defaultValue: "Download failed. Check your connection and try again.")
            case .mismatch: String(localized: "catalog.mismatch", defaultValue: "The package does not match the signed catalog.")
            }
        }
    }

    static func verify(_ signed: Data, publicKey: Data = key) throws -> [Entry] {
        let verifier = try Curve25519.Signing.PublicKey(rawRepresentation: publicKey)
        let data = Data(signed.dropFirst(64))
        guard verifier.isValidSignature(signed.prefix(64), for: data),
              let list = try? JSONDecoder().decode(List.self, from: data), list.catalogVersion == 2,
              Set(list.extensions.map(\.id)).count == list.extensions.count else { throw Failure.invalid }
        return try list.extensions.map { item in
            try ExtensionAPI.validateMinimum(item.minimumAppVersion)
            guard item.id.range(of: #"^[a-z0-9.-]+$"#, options: .regularExpression) != nil,
                  item.version.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil,
                  item.sha256.range(of: #"^[0-9a-f]{64}$"#, options: .regularExpression) != nil,
                  item.downloadURL == base.appendingPathComponent("\(item.id)-\(item.version).zip")
            else { throw Failure.invalid }
            return item
        }
    }

    static func cached() -> [Entry] {
        (try? verify(Data(contentsOf: cache))) ?? []
    }

    static func refresh() async throws -> [Entry] {
        async let signature = fetch(base.appendingPathComponent("catalog.sig"), limit: 64)
        async let json = fetch(base.appendingPathComponent("catalog.json"), limit: 1_048_576)
        let signed = try await signature + json
        let entries = try verify(signed)
        try? FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? signed.write(to: cache, options: .atomic)
        return entries
    }

    nonisolated private static func fetch(_ url: URL, limit: Int) async throws -> Data {
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.url == url else { throw Failure.download }
        if url.pathExtension == "zip", [404, 410].contains(http.statusCode) { throw Failure.missing }
        guard http.statusCode == 200,
              response.expectedContentLength <= limit else { throw Failure.download }
        var result = Data()
        for try await byte in bytes {
            guard result.count < limit else { throw Failure.download }
            result.append(byte)
        }
        return result
    }

    // A cached catalog can point to an archive retired by a newer publication.
    static func downloadCurrent(
        _ entry: Entry,
        load: (Entry) async throws -> URL = { try await download($0) },
        refreshCatalog: () async throws -> [Entry] = { try await refresh() },
        onRefresh: ([Entry]) -> Void
    ) async throws -> (Entry, URL) {
        do {
            return (entry, try await load(entry))
        } catch Failure.missing {
            let entries = try await refreshCatalog()
            onRefresh(entries)
            guard let replacement = entries.first(where: { $0.id == entry.id }),
                  replacement.author == entry.author, replacement.newer(than: entry.version)
            else { throw Failure.missing }
            return (replacement, try await load(replacement))
        }
    }

    static func download(_ entry: Entry) async throws -> URL {
        let data = try await fetch(entry.downloadURL, limit: 2_097_152)
        let scratch = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            return try unpack(data, entry: entry, in: scratch)
        } catch {
            try? FileManager.default.removeItem(at: scratch)
            throw error
        }
    }

    // The generator writes exactly two uncompressed ZIP records. Never extract
    // arbitrary archive paths, links, attributes or executable permissions.
    static func unpack(_ data: Data, entry: Entry, in scratch: URL) throws -> URL {
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == entry.sha256 else { throw Failure.mismatch }
        var cursor = 0
        func take(_ count: Int) throws -> Data {
            guard count <= data.count - cursor else { throw Failure.mismatch }
            defer { cursor += count }
            return data.subdata(in: cursor..<(cursor + count))
        }
        let folder = scratch.appendingPathComponent(entry.id + ".plupoextension")
        guard entry.entrypoint.range(of: #"^[a-zA-Z0-9_-][a-zA-Z0-9_.-]*\.(sh|bash|zsh|py|rb)$"#, options: .regularExpression) != nil
        else { throw Failure.mismatch }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for file in ["manifest.json", entry.entrypoint] {
            let header = try take(30)
            func number(_ offset: Int, _ length: Int) -> Int {
                header[offset..<(offset + length)].reversed().reduce(0) { ($0 << 8) | Int($1) }
            }
            guard number(0, 4) == 0x04034b50, number(6, 4) == 0,
                  number(18, 4) == number(22, 4), number(28, 2) == 0,
                  let name = String(data: try take(number(26, 2)), encoding: .utf8),
                  name.hasSuffix(".plupoextension/" + file) else { throw Failure.mismatch }
            let target = folder.appendingPathComponent(file)
            try take(number(18, 4)).write(to: target, options: .withoutOverwriting)
            if file == entry.entrypoint {
                try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: target.path)
            }
        }
        let manifest = try ExtensionAPI.Package(folder).manifest
        if let error = ExtensionAPI.requirement(manifest.minimumAppVersion) { throw error }
        guard manifest.minimumAppVersion == entry.minimumAppVersion, manifest.id == entry.id, manifest.version == entry.version, manifest.entrypoint == entry.entrypoint,
              manifest.description == entry.description, manifest.icon == entry.icon,
              manifest.name == entry.name, manifest.author == entry.author,
              manifest.homepage == entry.homepage, manifest.repository == entry.repository,
              manifest.license == entry.license, manifest.localizations == entry.localizations else { throw Failure.mismatch }
        return folder
    }
}
