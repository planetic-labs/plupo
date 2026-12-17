import AppKit
import UniformTypeIdentifiers
import CryptoKit

enum ExtensionAPI {
    static let limit = 1_048_576

    static let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"

    static func validateMinimum(_ minimum: String?) throws {
        if let minimum, minimum.range(of: #"\A(?:0|[1-9][0-9]{0,7})(?:\.(?:0|[1-9][0-9]{0,7})){2}\z"#, options: .regularExpression) == nil {
            throw Failure.invalid
        }
    }

    static func requirement(_ minimum: String?, current: String = appVersion) -> Failure? {
        guard let minimum, current.compare(minimum, options: .numeric) == .orderedAscending else { return nil }
        return .upgrade(minimum)
    }

    enum Kind: String, Codable { case file, folder, image, text, link, pdf }

    struct Manifest: Decodable, Equatable {
        let apiVersion: Int
        let id, name, version, entrypoint: String
        let author, description, icon: String?
        let accepts: [Kind]
        let output: String
        let minimumAppVersion: String?
        let settings: [ExtensionSettings.Field]?
        var fields: [ExtensionSettings.Field] { settings ?? [] }

        func accepts(_ item: ShelfItem) -> Bool {
            switch item.content {
            case .unavailableFile: return false
            case .file:
                if ShelfExtension.Filter.folders.accepts(item) { return accepts.contains(.folder) }
                return accepts.contains(.file)
                    || (accepts.contains(.image) && ShelfExtension.Filter.images.accepts(item))
                    || (accepts.contains(.pdf) && ShelfExtension.Filter.pdf.accepts(item))
            case .image: return accepts.contains(.image)
            case .text: return accepts.contains(.text)
            case .link: return accepts.contains(.link)
            }
        }
    }

    struct Package {
        let manifest: Manifest
        let executable: URL

        init(_ root: URL) throws {
            let info = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard root.pathExtension.lowercased() == "plupoextension", info.isDirectory == true,
                  info.isSymbolicLink == false else { throw Failure.invalid }
            let json = root.appendingPathComponent("manifest.json")
            guard Self.regular(json), let data = PlupoTemporaryFiles.readImportData(json, limit: 65536),
                  let spec = try? JSONDecoder().decode(Manifest.self, from: data) else { throw Failure.invalid }
            try ExtensionSettings.Field.validate(spec.fields)
            try validateMinimum(spec.minimumAppVersion)
            guard spec.apiVersion == 1 else { throw Failure.version }
            guard spec.id.range(of: #"^[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+$"#, options: .regularExpression) != nil,
                  !spec.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !spec.version.isEmpty, !spec.accepts.isEmpty,
                  ["none", "text", "files", "items"].contains(spec.output),
                  spec.entrypoint.range(of: #"^[a-zA-Z0-9_-][a-zA-Z0-9_.-]*\.(sh|bash|zsh|py|rb)$"#, options: .regularExpression) != nil
            else { throw Failure.invalid }
            let script = root.appendingPathComponent(spec.entrypoint)
            // App Sandbox can deny X_OK in the staging directory even for a 0700 script.
            // Validate the package mode here. NSUserUnixTask enforces access at launch.
            guard Self.regular(script),
                  let mode = try FileManager.default.attributesOfItem(atPath: script.path)[.posixPermissions] as? NSNumber,
                  mode.intValue & 0o111 != 0 else { throw Failure.permissions }
            guard let reader = try? FileHandle(forReadingFrom: script) else { throw Failure.invalid }
            defer { try? reader.close() }
            guard try reader.read(upToCount: 2) == Data("#!".utf8) else { throw Failure.invalid }
            manifest = spec
            executable = script
        }

        private static func regular(_ url: URL) -> Bool {
            let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            return info?.isRegularFile == true && info?.isSymbolicLink == false
        }
    }

    enum Failure: LocalizedError {
        case invalid, permissions, version, response, timeout, clipboard, upgrade(String), reported(String)
        var errorDescription: String? {
            switch self {
            case .upgrade(let version): String(localized: "extensions.api.upgrade", defaultValue: "Requires Plupo \(version) or later.")
            case .permissions: String(localized: "extensions.api.permissions", defaultValue: "The extension script is missing execute permission.")
            case .invalid: String(localized: "extensions.api.invalid", defaultValue: "Check manifest.json and the executable script in the extension folder.")
            case .version: String(localized: "extensions.api.version", defaultValue: "This extension requires an unsupported API version.")
            case .response: String(localized: "extensions.api.response", defaultValue: "The extension returned an invalid result.")
            case .timeout: String(localized: "extensions.api.timeout", defaultValue: "Plupo stopped waiting after 30 seconds. The script may still be running.")
            case .clipboard: String(localized: "extensions.output.error", defaultValue: "Could not copy the extension results to the clipboard.")
            case .reported(let message): message
            }
        }
    }

    struct Context: Encodable {
        let appVersion = ExtensionAPI.appVersion
        let locale = Locale.current.identifier
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "x86_64"
        #endif
        let systemVersion: String

        init() {
            let os = ProcessInfo.processInfo.operatingSystemVersion
            systemVersion = "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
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

    struct Profile: Encodable {
        let id, name, destination: String
    }

    struct Input: Encodable {
        let profile: Profile
        let operationId: UUID
        let context = Context()
        let settings: [String: ExtensionSettings.Value]
        let dataPath, tempPath: String
        let apiVersion = 1
        let extensionPath: String
        let items: [Item]
        struct Item: Encodable {
            let type: Kind
            let path: String
            let id: UUID
            let name, contentType: String
            let isTemporary: Bool
        }
    }

    private struct Reply: Decodable {
        let status: String
        let message: String?
        let items: [Item]?
        struct Item: Decodable {
            let type: Kind
            let text, path: String?
        }
    }

    static func decode(_ data: Data, output: String) throws -> [ShelfItem] {
        guard data.count <= limit, let reply = try? JSONDecoder().decode(Reply.self, from: data) else {
            throw Failure.response
        }
        if reply.status == "error", let message = reply.message, !message.isEmpty {
            throw Failure.reported(String(message.prefix(512)))
        }
        guard reply.status == "success", let items = reply.items, items.count <= 100 else { throw Failure.response }
        return try items.map { item in
            switch item.type {
            case .text where output == "text" || output == "items":
                guard let text = item.text, !text.isEmpty else { throw Failure.response }
                return ShelfItem(content: .text(text))
            case .file where output == "files" || output == "items":
                guard let path = item.path, path.hasPrefix("/"), !path.contains("\0") else { throw Failure.response }
                let url = URL(fileURLWithPath: path)
                guard FileManager.default.isReadableFile(atPath: path),
                      (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
                else { throw CocoaError(.fileReadNoPermission) }
                return ShelfItem(content: .file(url))
            default: throw Failure.response
            }
        }
    }

    static func run(_ package: Package, items: [ShelfItem], sources: [ShelfItem.ExportSource],
                    profile: Profile? = nil, context: ActionContext? = nil, dataRoot: URL = defaultDataRoot, defaults: UserDefaults = .standard) async throws -> [ShelfItem] {
        guard !items.isEmpty, items.count == sources.count, items.count <= 100,
              items.allSatisfy(package.manifest.accepts) else { throw Failure.invalid }
        let checked = try Package(package.executable.deletingLastPathComponent())
        guard checked.executable == package.executable, checked.manifest == package.manifest else { throw Failure.invalid }
        if let error = requirement(checked.manifest.minimumAppVersion) { throw error }
        let profile = profile ?? Profile(id: "default", name: checked.manifest.name,
                                         destination: checked.manifest.output == "none" ? "discard" : "shelf")
        guard profile.id == "default" || UUID(uuidString: profile.id) != nil else { throw Failure.invalid }
        let storageID = checked.manifest.id + (profile.id == "default" ? "" : ":" + profile.id)
        let settings = try ExtensionSettings.Store(id: storageID, defaults: defaults).input(checked.manifest.fields)
        let urls = try await Task.detached { try sources.map { try $0.prepare(forArchive: true) } }.value
        let access = ScopedFileAccess(urls)
        defer { withExtendedLifetime(access) {} }
        let data = try dataDirectory(for: storageID, in: dataRoot)
        let temp = try PlupoTemporaryFiles.makeOwnedDirectory(in: PlupoTemporaryFiles.session.appendingPathComponent("imported"))
        var keepFiles = false
        defer { if !keepFiles { try? FileManager.default.removeItem(at: temp) } }
        let inputs = zip(items, urls).map { item, url in
            let kind: Kind
            switch item.content {
            case .file: kind = ShelfExtension.Filter.folders.accepts(item) ? .folder : .file
            case .image: kind = .image
            case .text: kind = .text
            case .link: kind = .link
            case .unavailableFile: preconditionFailure()
            }
            let temporary: Bool = switch PlupoTemporaryFiles.kind(of: url) {
            case .original, .managed: false
            case .archive, .imported, .export: true
            }
            let contentType = kind == .folder ? UTType.folder :
                (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType) ?? UTType(filenameExtension: url.pathExtension) ?? .data
            return Input.Item(type: kind, path: url.path, id: item.id, name: url.lastPathComponent,
                              contentType: contentType.identifier, isTemporary: temporary)
        }
        let input = Input(profile: profile, operationId: context?.id ?? UUID(), settings: settings, dataPath: data.path, tempPath: temp.path,
                          extensionPath: checked.executable.deletingLastPathComponent().path, items: inputs)
        let task = try NSUserUnixTask(url: checked.executable)
        try Task.checkCancellation()
        let result = try await exchange(task, input: JSONEncoder().encode(input), context: context)
        let cards = try decode(result, output: checked.manifest.output)
        keepFiles = cards.contains { card in
            guard case .file(let url) = card.content else { return false }
            return PlupoTemporaryFiles.isInside(url, root: temp)
        }
        return cards
    }

    struct ResponseStream {
        private struct Event: Decodable {
            let status: String
            let progress: Double?
            let message: String?
        }
        private(set) var result = Data()
        private var received = 0
        private var offset = 0
        private var readingFinal = false

        mutating func append(_ bytes: Data, context: ActionContext?) throws {
            received += bytes.count
            guard received <= ExtensionAPI.limit else { throw CocoaError(.fileReadTooLarge) }
            result.append(bytes)
            guard !readingFinal else { throw Failure.response }
            while let end = result[offset...].firstIndex(of: 10) {
                let line = result[..<end]
                if !line.allSatisfy({ $0 == 32 || $0 == 13 || $0 == 9 }) {
                    guard let event = try? JSONDecoder().decode(Event.self, from: line),
                          ["progress", "success", "error"].contains(event.status) else { throw Failure.response }
                    if event.status != "progress" {
                        guard result.index(after: end) == result.endIndex else { throw Failure.response }
                        readingFinal = true
                        return
                    }
                    if let value = event.progress, !(0...1).contains(value) { throw Failure.response }
                    context?.report(event.progress, event.message.map { String($0.prefix(160)) })
                }
                result.removeSubrange(...end)
                offset = result.startIndex
            }
            offset = result.endIndex
        }
    }

    private final class Completion {
        var result: Result<Void, Error>?
    }

    // Anonymous input avoids blocking on scripts that never read stdin. Poll stdout
    // without blocking the main actor or retaining unbounded data from a script.
    static func exchange(_ task: NSUserUnixTask, input: Data, context: ActionContext? = nil, timeout: Duration = .seconds(30)) async throws -> Data {
        guard input.count <= limit else { throw Failure.invalid }
        guard let file = tmpfile() else { throw CocoaError(.fileWriteUnknown) }
        defer { fclose(file) }
        let handle = FileHandle(fileDescriptor: fileno(file), closeOnDealloc: false)
        try handle.write(contentsOf: input)
        try handle.seek(toOffset: 0)
        task.standardInput = handle
        let pipe = Pipe()
        let reader = pipe.fileHandleForReading
        defer { try? reader.close(); try? pipe.fileHandleForWriting.close() }
        task.standardOutput = pipe.fileHandleForWriting
        let fd = reader.fileDescriptor
        guard fcntl(fd, F_SETFL, O_NONBLOCK) != -1 else { throw CocoaError(.fileReadUnknown) }
        let completion = Completion()
        let deadline = ContinuousClock.now.advanced(by: timeout)
        Task { @MainActor in
            do {
                try await task.execute(withArguments: [])
                completion.result = .success(())
            } catch {
                completion.result = .failure(error)
            }
        }
        var stream = ResponseStream()
        var bytes = [UInt8](repeating: 0, count: 65536)
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            let count = read(fd, &bytes, bytes.count)
            if count > 0 {
                try stream.append(Data(bytes.prefix(count)), context: context)
            } else if count < 0 && errno != EAGAIN && errno != EINTR {
                throw CocoaError(.fileReadUnknown)
            } else if let status = completion.result {
                try status.get()
                return stream.result
            } else {
                try await Task.sleep(for: .milliseconds(15))
            }
        }
        throw Failure.timeout
    }
}
