import AppKit

// Host-owned installation receipts. Never infer ownership from a manifest or executable path.
struct ExtensionInstallations {
    enum Source: String, Codable { case manual, catalog }
    struct External: Codable, Equatable {
        let provider: String
        let packageID: String
        let executable: URL
    }
    enum Owner: Codable, Equatable {
        case managed(Source)
        case unregistered
        case external(External)
        case unknown

        var isManaged: Bool {
            if case .managed = self { return true }
            return false
        }
    }
    enum Status: Equatable { case ready, unavailable, needsRegistration }
    let defaults: UserDefaults

    private func key(_ id: String) -> String { "extensions.installation." + id }

    private struct Receipt: Codable {
        let owner: Owner
        let path: String
        let fingerprint: Data
    }

    private func receipt(_ id: String) -> Receipt? {
        guard let data = defaults.data(forKey: key(id)) else { return nil }
        return try? JSONDecoder().decode(Receipt.self, from: data)
    }

    func owner(of id: String) -> Owner {
        guard defaults.object(forKey: key(id)) != nil else { return .unregistered }
        return receipt(id)?.owner ?? .unknown
    }

    func requireManaged(_ id: String) throws {
        guard owner(of: id).isManaged else { throw ExtensionAPI.Failure.invalid }
    }

    func requireInstallable(_ id: String) throws {
        let current = owner(of: id)
        guard current == .unregistered || current.isManaged else { throw ExtensionAPI.Failure.invalid }
    }

    fileprivate func record(_ owner: Owner, package: ExtensionAPI.Package, at url: URL) throws {
        let value = Receipt(owner: owner, path: url.resolvingSymlinksInPath().path, fingerprint: package.fingerprint)
        defaults.set(try JSONEncoder().encode(value), forKey: key(package.manifest.id))
    }

    fileprivate func forget(_ id: String) { defaults.removeObject(forKey: key(id)) }

    // Only a future trusted registration flow may call this after explicit user consent.
    // The adapter stays in Application Scripts. Never resolve a provider's stable symlink
    // to a versioned target, or execute a command taken from a receipt.
    func registerExternal(_ adapter: ExtensionAPI.Package, provider: String, packageID: String,
                          executable: URL) throws {
        let id = adapter.manifest.id
        guard !ExtensionInstallAccess.pending(defaults).contains(id),
              !provider.isEmpty, !packageID.isEmpty, executable.isFileURL,
              FileManager.default.isExecutableFile(atPath: executable.path) else { throw ExtensionAPI.Failure.invalid }
        switch owner(of: id) {
        case .unregistered: break
        case .external(let old) where old.provider == provider && old.packageID == packageID: break
        default: throw ExtensionAPI.Failure.invalid
        }
        let reference = External(provider: provider, packageID: packageID, executable: executable)
        try record(.external(reference), package: adapter, at: adapter.executable.deletingLastPathComponent())
    }

    func status(_ owner: Owner, adapter: ExtensionAPI.Package) -> Status {
        guard let saved = receipt(adapter.manifest.id), saved.owner == owner,
              saved.path == adapter.executable.deletingLastPathComponent().resolvingSymlinksInPath().path,
              saved.fingerprint == adapter.fingerprint else { return .needsRegistration }
        switch owner {
        case .managed(.catalog):
            // Catalog archives contain exactly these two files. Extra modules could
            // shadow imports without changing the approved entrypoint.
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: saved.path),
                  Set(names).subtracting([".DS_Store"]) == ["manifest.json", adapter.manifest.entrypoint]
            else { return .needsRegistration }
            return .ready
        case .managed(.manual): return .ready
        case .unregistered, .unknown: return .needsRegistration
        case .external(let reference):
            guard reference.executable.isFileURL,
                  FileManager.default.isExecutableFile(atPath: reference.executable.path) else { return .unavailable }
            return .ready
        }
    }
}

enum ShelfUserAction {
    nonisolated static var directory: URL? {
        FileManager.default.urls(for: .applicationScriptsDirectory, in: .userDomainMask).first
    }

    static func installedActions() -> [URL] {
        guard let directory,
              let urls = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                                    options: .skipsHiddenFiles) else { return [] }
        return urls.filter { $0.pathExtension.lowercased() == "plupoextension" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    static func isInstalledAction(_ url: URL) -> Bool {
        guard let directory else { return false }
        return isAction(url, in: directory)
    }

    static func isAction(_ url: URL, in directory: URL) -> Bool {
        url.deletingLastPathComponent().resolvingSymlinksInPath() == directory.resolvingSymlinksInPath()
            && (try? ExtensionAPI.Package(url)) != nil
    }

    static func install(_ source: URL, in folder: URL, replacing old: URL? = nil,
                        source origin: ExtensionInstallations.Source = .manual, defaults: UserDefaults = .standard) throws {
        let package = try ExtensionAPI.Package(source)
        let manifest = package.manifest
        if let error = ExtensionAPI.requirement(manifest.minimumAppVersion) { throw error }
        let installations = ExtensionInstallations(defaults: defaults)
        guard installations.owner(of: manifest.id) == (old == nil ? .unregistered : .managed(origin)),
              !ExtensionInstallAccess.pending(defaults).contains(manifest.id)
        else { throw ExtensionAPI.Failure.invalid }
        let target = folder.appendingPathComponent(old?.lastPathComponent ?? source.lastPathComponent)
        let existing = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        for url in existing where url.lastPathComponent != target.lastPathComponent && url.pathExtension.lowercased() == "plupoextension" {
            if (try? ExtensionAPI.Package(url).manifest.id) == manifest.id { throw CocoaError(.fileWriteFileExists) }
        }
        // A manually copied package can be registered in place through Install Extension.
        if old == nil, origin == .manual, source.standardizedFileURL.path == target.standardizedFileURL.path {
            guard installations.owner(of: manifest.id) == .unregistered else { throw CocoaError(.fileWriteFileExists) }
            try installations.record(.managed(.manual), package: package, at: target)
            return
        }
        try PlupoTemporaryFiles.validateDestination(target, for: source)
        let files = FileManager.default
        let staging = folder.appendingPathComponent(".stage-\(UUID().uuidString).plupoextension")
        try files.copyItem(at: source, to: staging)
        defer { try? files.removeItem(at: staging) }
        guard try ExtensionAPI.Package(staging).fingerprint == package.fingerprint else { throw ExtensionAPI.Failure.invalid }
        if let old {
            let previous = try ExtensionAPI.Package(target)
            guard installations.status(.managed(origin), adapter: previous) == .ready,
                  previous.manifest.author == manifest.author,
                  old.standardizedFileURL.path == target.standardizedFileURL.path,
                  try ExtensionAPI.Package(target).manifest.id == manifest.id else { throw ExtensionAPI.Failure.invalid }
            _ = try files.replaceItemAt(target, withItemAt: staging, options: .usingNewMetadataOnly)
        } else {
            try files.moveItem(at: staging, to: target)
        }
        try installations.record(.managed(origin), package: package, at: target)
    }

    static func openDirectory() throws {
        guard let directory else { throw CocoaError(.fileNoSuchFile) }
        let files = FileManager.default
        do {
            let folder = try files.url(for: .applicationScriptsDirectory, in: .userDomainMask,
                                       appropriateFor: nil, create: true)
            guard NSWorkspace.shared.open(folder) else { throw CocoaError(.fileReadNoPermission) }
        } catch {
            // Finder can create the app's folder if the sandbox cannot create it.
            if files.fileExists(atPath: directory.deletingLastPathComponent().path) {
                _ = NSWorkspace.shared.open(directory.deletingLastPathComponent())
            }
            throw error
        }
    }
}

/// Scope installation, updates and removal to the same Application Scripts folder.
struct ExtensionInstallAccess {
    static let key = "extensions.installFolderBookmark"
    let directory: URL
    var defaults: UserDefaults = .standard
    var access: FileBookmarkAccess = .readWrite

    private func matches(_ folder: URL) -> Bool {
        guard folder.isFileURL, let info = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              info.isDirectory == true, info.isSymbolicLink == false else { return false }
        return folder.resolvingSymlinksInPath().path == directory.resolvingSymlinksInPath().path
    }

    private func remember(_ folder: URL) {
        if let data = try? access.bookmark(for: folder) {
            defaults.set(data, forKey: Self.key)
        }
    }

    static func denied(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == NSPOSIXErrorDomain { return ns.code == Int(EACCES) || ns.code == Int(EPERM) }
        return (error as? CocoaError).map { $0.code == .fileWriteNoPermission || $0.code == .fileReadNoPermission } ?? false
    }

    enum RemovalChoice { case keepData, trashData, cancel }

    func remove(_ entry: ShelfExtension, dataRoot: URL = ExtensionAPI.defaultDataRoot,
                confirm: () -> RemovalChoice, choose: () -> URL?,
                trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) throws -> Bool {
        guard entry.profileID == nil else { throw ExtensionAPI.Failure.invalid }
        let installations = ExtensionInstallations(defaults: defaults)
        let id = entry.package.manifest.id
        try installations.requireManaged(id)
        let profiles = entry.profiles(in: defaults)
        let data = ExtensionAPI.dataURL(for: entry.storageID, in: dataRoot)
        let files = FileManager.default
        let store = ExtensionSettings.Store(id: entry.storageID, defaults: defaults)
        var empty = true
        if files.fileExists(atPath: data.path) {
            guard try dataRoot.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false,
                  try data.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else { throw ExtensionAPI.Failure.invalid }
            empty = try files.contentsOfDirectory(atPath: data.path).isEmpty
        }
        let choice: RemovalChoice = !empty || store.hasData || !profiles.isEmpty ? confirm() : .keepData
        guard choice != .cancel else { return false }
        let removed = try perform(choose: choose) { folder in
            let target = folder.appendingPathComponent(entry.url.lastPathComponent)
            guard try ExtensionAPI.Package(target).fingerprint == entry.package.fingerprint,
                  installations.owner(of: id) == entry.owner else {
                throw ExtensionAPI.Failure.invalid
            }
            try installations.requireManaged(id)
            try trash(target)
            if choice == .trashData {
                defaults.set(profiles.map(\.storageID) + [entry.storageID], forKey: Self.cleanupPrefix + id)
            }
            installations.forget(id)
            entry.clearSettings(from: defaults)
        }
        guard removed else { return false }
        if choice == .trashData {
            try finishCleanup(id: id, dataRoot: dataRoot, trash: trash)
        } else {
            for var profile in profiles {
                profile.settings.enabled = false
                profile.settings.pinnedToMenu = false
                profile.save(to: defaults)
                try ExtensionSettings.Store(id: profile.storageID, defaults: defaults).remove(keepingData: true)
            }
            try store.remove(keepingData: true)
            if empty, (try? dataRoot.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false {
                _ = rmdir(data.path)
            }
        }
        return true
    }

    private static let cleanupPrefix = "extensions.cleanup."

    static func pending(_ defaults: UserDefaults) -> [String] {
        defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix(cleanupPrefix) }
            .map { String($0.dropFirst(cleanupPrefix.count)) }.sorted()
    }

    // Only data and credential cleanup is retried. Never trash a package twice.
    func finishCleanup(id: String, dataRoot: URL = ExtensionAPI.defaultDataRoot,
                       trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) throws {
        let key = Self.cleanupPrefix + id
        guard let ids = defaults.stringArray(forKey: key),
              ExtensionInstallations(defaults: defaults).owner(of: id) == .unregistered else { throw ExtensionAPI.Failure.invalid }
        for storageID in ids {
            let folder = ExtensionAPI.dataURL(for: storageID, in: dataRoot)
            if FileManager.default.fileExists(atPath: folder.path) {
                guard try dataRoot.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false,
                      try folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false
                else { throw ExtensionAPI.Failure.invalid }
                try trash(folder)
            }
            try ExtensionSettings.Store(id: storageID, defaults: defaults).remove(keepingData: false)
            defaults.removeObject(forKey: "shelfExtension.v1.package." + storageID)
        }
        defaults.removeObject(forKey: "extensions.profiles." + id)
        defaults.removeObject(forKey: key)
    }

    func perform(choose: () -> URL?, operation: (URL) throws -> Void) throws -> Bool {
        if let data = defaults.data(forKey: Self.key) {
            if let saved = try? access.resolve(data) {
                let folder = saved.url
                let grant = ScopedFileAccess([folder])
                defer { withExtendedLifetime(grant) {} }
                if matches(folder) {
                    do {
                        try operation(folder)
                        if saved.isStale { remember(folder) }
                        return true
                    } catch where Self.denied(error) {
                        // Drop the revoked grant and ask once below.
                    }
                }
            }
            defaults.removeObject(forKey: Self.key)
        }
        guard let folder = choose() else { return false }
        let grant = ScopedFileAccess([folder])
        defer { withExtendedLifetime(grant) {} }
        guard matches(folder) else { throw CocoaError(.fileWriteInvalidFileName) }
        try operation(folder)
        remember(folder)
        return true
    }
}
