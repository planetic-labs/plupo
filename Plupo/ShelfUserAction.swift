import AppKit

enum ShelfUserAction {
    nonisolated private static let shellExtensions: Set<String> = ["sh", "bash", "zsh", "command"]

    nonisolated static var directory: URL? {
        FileManager.default.urls(for: .applicationScriptsDirectory, in: .userDomainMask).first
    }

    static func installedActions() -> [URL] {
        guard let directory,
              let urls = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                                    options: .skipsHiddenFiles) else { return [] }
        return urls.filter(isInstalledAction)
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    nonisolated private static func isInstalledAction(_ url: URL) -> Bool {
        guard let directory,
              url.deletingLastPathComponent().resolvingSymlinksInPath() == directory.resolvingSymlinksInPath(),
              let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey]),
              values.isSymbolicLink == false else { return false }
        let ext = url.pathExtension.lowercased()
        if ext == "workflow" { return values.isDirectory == true || values.isRegularFile == true }
        return shellExtensions.contains(ext) && values.isRegularFile == true
            && FileManager.default.isExecutableFile(atPath: url.path)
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

    static func run(_ action: URL, with sources: [ShelfItem.ExportSource]) async throws {
        guard isInstalledAction(action) else { throw CocoaError(.fileReadNoPermission) }
        let urls = try await Task.detached(priority: .userInitiated) {
            try sources.map { try $0.prepare(forArchive: true) }
        }.value
        guard isInstalledAction(action) else { throw CocoaError(.fileReadNoPermission) }
        let access = ScopedFileAccess(urls)
        defer { withExtendedLifetime(access) {} }

        if action.pathExtension.lowercased() == "workflow" {
            let task = try NSUserAutomatorTask(url: action)
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                task.execute(withInput: urls as NSArray) { _, error in
                    if let error { continuation.resume(throwing: error) }
                    else { continuation.resume() }
                }
            }
        } else {
            let task = try NSUserUnixTask(url: action)
            try await task.execute(withArguments: urls.map(\.path))
        }
    }
}
