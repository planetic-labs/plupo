import Foundation
import UniformTypeIdentifiers

extension ExtensionAPI.Manifest {
    func accepts(_ item: ShelfItem, selection: ExtensionAPI.Selection? = nil) -> Bool {
        let input = selection ?? self.input
        switch item.content {
        case .unavailableFile: return false
        case .file:
            if ShelfExtension.Filter.folders.accepts(item) { return input.types.contains(.folder) }
            return input.types.contains(.file)
                || (input.types.contains(.image) && ShelfExtension.Filter.images.accepts(item))
                || (input.types.contains(.pdf) && ShelfExtension.Filter.pdf.accepts(item))
        case .image: return input.types.contains(.image)
        case .text: return input.types.contains(.text)
        case .link: return input.types.contains(.link)
        }
    }
}

extension ExtensionAPI {
    private static func representations(_ items: [ShelfItem], urls: [URL]) throws -> [Input.Item] {
        var inlineBudget = 65_536
        return try zip(items, urls).map { item, url in
            let kind: Input.Item.Kind
            var text, link: String?
            switch item.content {
            case .file: kind = ShelfExtension.Filter.folders.accepts(item) ? .folder : .file
            case .image: kind = .image
            case .text(let value):
                kind = .text
                if value.utf8.count <= inlineBudget { text = value; inlineBudget -= value.utf8.count }
            case .link(let value, _): kind = .link; link = value.absoluteString
            case .unavailableFile: throw CocoaError(.fileReadNoSuchFile)
            }
            let temporary: Bool = switch PlupoTemporaryFiles.kind(of: url) {
            case .original, .managed: false
            case .archive, .imported, .export: true
            }
            let metadata = try? url.resourceValues(forKeys: [.contentTypeKey, .fileSizeKey])
            let contentType = kind == .folder ? UTType.folder :
                metadata?.contentType ?? UTType(filenameExtension: url.pathExtension) ?? .data
            return Input.Item(type: kind, path: url.path, id: item.id, name: url.lastPathComponent,
                              contentType: contentType.identifier, isTemporary: temporary, text: text, url: link,
                              sizeBytes: kind == .folder ? nil : metadata?.fileSize.map(Int64.init))
        }
    }

    static func cards(from reply: Reply, output: Output) throws -> [ShelfItem] {
        switch reply.status {
        case .error:
            guard let message = reply.message, !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { throw Failure.result("message") }
            if let code = reply.code, code.range(of: #"\A[A-Za-z0-9_.-]{1,64}\z"#, options: .regularExpression) == nil {
                throw Failure.result("code")
            }
            throw Failure.reported(String(message.prefix(512)), code: reply.code, retryable: reply.retryable ?? true)
        case .success: break
        case .progress: throw Failure.response
        }
        if output.types.isEmpty && reply.items == nil { return [] }
        guard let items = reply.items, items.count <= maxItems else { throw Failure.result("items") }
        return try items.enumerated().map { index, item in
            let key = "items[\(index)]"
            guard output.types.contains(item.type) else { throw Failure.result(key + ".type") }
            switch item.type {
            case .text:
                guard let text = item.text, !text.isEmpty else { throw Failure.result(key + ".text") }
                return ShelfItem(content: .text(text))
            case .link:
                guard let value = item.url, let url = URL(string: value, encodingInvalidCharacters: false),
                      ShelfItem.isWebLink(url), let host = url.host, !host.isEmpty else { throw Failure.result(key + ".url") }
                return ShelfItem(content: .link(url, title: item.title))
            case .file:
                guard let path = item.path, path.hasPrefix("/"), !path.contains("\0") else { throw Failure.result(key + ".path") }
                let url = URL(fileURLWithPath: path)
                guard FileManager.default.isReadableFile(atPath: path),
                      (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
                else { throw Failure.result(key + ".path") }
                return ShelfItem(content: .file(url))
            }
        }
    }

    static func run(_ package: Package, items: [ShelfItem],
                    actionID: String = "default", parameters: [String: String] = [:],
                    source: Source = .shelf, profile: Profile? = nil, context: ActionContext? = nil, dataRoot: URL = defaultDataRoot,
                    defaults: UserDefaults = .standard, vault: ExtensionSettings.Vault? = nil,
                    hostVersion override: String? = nil, validateInstallation: (() throws -> Void)? = nil) async throws -> [ShelfItem] {
        let hostVersion = override ?? appVersion
        try Task.checkCancellation()
        guard let action = package.manifest.commands().first(where: { $0.id == actionID }) else { throw Failure.invalid }
        let rules = package.manifest.rules(for: action)
        let selection = rules.input
        let values = try ExtensionSettings.Field.values(action.parameters ?? [], edits: parameters)
        guard selection.allows(items.count),
              items.allSatisfy({ package.manifest.accepts($0, selection: selection) }) else { throw CocoaError(.fileReadUnsupportedScheme) }
        let checked = try Package(package.executable.deletingLastPathComponent())
        guard checked.executable == package.executable, checked.fingerprint == package.fingerprint else { throw Failure.invalid }
        if let error = requirement(checked.manifest.minimumAppVersion, current: hostVersion) { throw error }
        try checkInterpreter(checked.executable)
        let profile = profile ?? Profile(id: "default", name: checked.manifest.displayName,
                                         destination: rules.destination())
        guard profile.id == "default" || UUID(uuidString: profile.id) != nil else { throw Failure.invalid }
        let storageID = profile.storageID(for: checked.manifest.id)
        try validateInstallation?()
        let sources = items.compactMap(\.exportSource)
        guard items.count == sources.count else { throw CocoaError(.fileReadNoSuchFile) }
        let urls = try await Task.detached { try sources.map { try $0.prepare(forArchive: true) } }.value
        urls.forEach(PlupoTemporaryFiles.handedOff)
        let access = ScopedFileAccess(urls)
        defer { withExtendedLifetime(access) {} }
        try Task.checkCancellation()
        try validateInstallation?()
        let settings = try ExtensionSettings.Store(id: storageID, defaults: defaults, vault: vault ?? .system).input(checked.manifest.fields)
        let data = try dataDirectory(for: storageID, in: dataRoot)
        let temp = try PlupoTemporaryFiles.makeOwnedDirectory(in: PlupoTemporaryFiles.session.appendingPathComponent("imported"))
        var keepFiles = false
        defer { if !keepFiles { try? FileManager.default.removeItem(at: temp) } }
        let running = temp.appendingPathComponent(".plupo-running")
        try Data().write(to: running, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: running) }
        let input = Input(profile: profile, operation: .init(id: context?.id ?? UUID(), source: source, actionId: actionID),
                          extension: .init(id: checked.manifest.id, version: checked.manifest.version),
                          environment: Context(appVersion: hostVersion),
                          paths: .init(extension: checked.executable.deletingLastPathComponent().path,
                                       data: data.path, temp: temp.path, running: running.path),
                          settings: settings, parameters: values, items: try representations(items, urls: urls))
        try Task.checkCancellation()
        try validateInstallation?()
        let result = try await exchange(executable: checked.executable, request: input, context: context,
                                        timeout: .seconds(rules.timeout))
        try Task.checkCancellation()
        let cards = try cards(from: result, output: rules.output)
        keepFiles = cards.contains { card in
            guard case .file(let url) = card.content else { return false }
            return PlupoTemporaryFiles.isInside(url, root: temp)
        }
        return cards
    }
}
