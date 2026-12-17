import AppKit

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

    static func install(_ source: URL, in folder: URL, replacing old: URL? = nil) throws {
        guard isAction(source, in: source.deletingLastPathComponent()) else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        let manifest = try ExtensionAPI.Package(source).manifest
        if let error = ExtensionAPI.requirement(manifest.minimumAppVersion) { throw error }
        let target = folder.appendingPathComponent(old?.lastPathComponent ?? source.lastPathComponent)
        let existing = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        for url in existing where url.lastPathComponent != target.lastPathComponent && url.pathExtension.lowercased() == "plupoextension" {
            if (try? ExtensionAPI.Package(url).manifest.id) == manifest.id { throw CocoaError(.fileWriteFileExists) }
        }
        try PlupoTemporaryFiles.validateDestination(target, for: source)
        let files = FileManager.default
        let staging = folder.appendingPathComponent(".stage-\(UUID().uuidString).plupoextension")
        try files.copyItem(at: source, to: staging)
        defer { try? files.removeItem(at: staging) }
        guard try ExtensionAPI.Package(staging).manifest == manifest else { throw ExtensionAPI.Failure.invalid }
        if let old {
            guard old.standardizedFileURL.path == target.standardizedFileURL.path,
                  try ExtensionAPI.Package(target).manifest.id == manifest.id else { throw ExtensionAPI.Failure.invalid }
            _ = try files.replaceItemAt(target, withItemAt: staging, options: .usingNewMetadataOnly)
        } else {
            try files.moveItem(at: staging, to: target)
        }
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
            guard try ExtensionAPI.Package(target).manifest.id == entry.package.manifest.id else {
                throw ExtensionAPI.Failure.invalid
            }
            try trash(target)
            entry.clearSettings(from: defaults)
        }
        guard removed else { return false }
        // Never retry package removal if moving its separate data folder fails.
        for var profile in profiles {
            if choice == .trashData {
                try profile.deleteProfile(in: defaults, dataRoot: dataRoot, trash: trash)
            } else {
                profile.settings.enabled = false
                profile.settings.pinnedToMenu = false
                profile.save(to: defaults)
                try ExtensionSettings.Store(id: profile.storageID, defaults: defaults).remove(keepingData: true)
            }
        }
        try store.remove(keepingData: choice == .keepData)
        if choice == .trashData && !empty {
            guard try dataRoot.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false, try data.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else { throw ExtensionAPI.Failure.invalid }
            try trash(data)
        } else if empty, (try? dataRoot.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false {
            // rmdir cannot remove files created while the permission panel was open.
            _ = rmdir(data.path)
        }
        return true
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
