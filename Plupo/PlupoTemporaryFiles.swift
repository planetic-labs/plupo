import Foundation

// Exports must outlive the drag session: destinations may read them asynchronously.
enum PlupoTemporaryFiles {
    nonisolated static let maximumImportBytes = 16 * 1024 * 1024
    nonisolated static let maximumBatchBytes = 48 * 1024 * 1024
    nonisolated static let maximumImportItems = 32

    nonisolated static func readImportData(_ url: URL, limit: Int = maximumImportBytes) -> Data? {
        guard ShelfItem.isLocalFileURL(url),
              let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true, let size = values.fileSize, size <= limit,
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: limit + 1), data.count <= limit else { return nil }
        return data
    }
    nonisolated enum Kind: String { case original, export, imported, archive, managed }

    nonisolated static let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("Plupo-TransferSessions", isDirectory: true)
    nonisolated private static let legacyDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("Plupo-DragExports", isDirectory: true)
    nonisolated static let session = directory.appendingPathComponent("session-\(getpid())-\(UUID())", isDirectory: true)
    nonisolated static let managed = URL.applicationSupportDirectory
        .appendingPathComponent("Plupo/Managed Files", isDirectory: true)
    nonisolated private static let maximumExportBytes = 128 * 1024 * 1024
    private nonisolated final class ExportStorage: @unchecked Sendable {
        let lock = NSLock()
        var bytes = 0
    }

    nonisolated private static let exports = ExportStorage()

    nonisolated static func kind(of url: URL) -> Kind {
        if isInside(url, root: managed) { return .managed }
        if isInside(url, root: legacyDirectory) { return .export }
        guard isInside(url, root: directory) else { return .original }
        let components = canonicalPath(url).split(separator: "/")
        let rootCount = canonicalPath(directory).split(separator: "/").count
        guard components.count > rootCount + 1 else { return .export }
        return Kind(rawValue: String(components[rootCount + 1])) ?? .export
    }

    nonisolated static func writeExport(_ data: Data, itemID: UUID, fileName: String, kind: Kind = .export) -> URL? {
        exports.lock.lock()
        defer { exports.lock.unlock() }
        let folder = session.appendingPathComponent(kind.rawValue, isDirectory: true)
            .appendingPathComponent(itemID.uuidString, isDirectory: true)
        let name = (fileName as NSString).lastPathComponent
        let safeName = name.isEmpty || name == "." || name == ".." || name.contains("/") ? "Export" : name
        let url = folder.appendingPathComponent(safeName)
        if FileManager.default.fileExists(atPath: url.path) {
            retainForHandoff(url)
            return url
        }
        if kind == .export && data.count > maximumExportBytes - exports.bytes { reclaimExpiredExports() }
        guard kind != .export || data.count <= maximumExportBytes - exports.bytes else { return nil }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            if kind == .export { exports.bytes += data.count }
            retainForHandoff(url)
            return url
        } catch { return nil }
    }

    static func cleanupExpiredSessions(in root: URL = directory, now: Date = Date()) {
        let files = FileManager.default
        guard let folders = try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        for folder in folders {
            let parts = folder.lastPathComponent.split(separator: "-", maxSplits: 2)
            guard parts.count == 3, parts[0] == "session", let pid = Int32(parts[1]), pid > 0,
                  UUID(uuidString: String(parts[2])) != nil,
                  let modified = try? folder.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  now.timeIntervalSince(modified) >= 24 * 60 * 60,
                  kill(pid, 0) != 0, errno == ESRCH else { continue }
            try? files.removeItem(at: folder)
        }
    }

    nonisolated static func finishSession() {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: session.path)
    }

    nonisolated static func retainForHandoff(_ url: URL) {
        guard isInside(url, root: session) else { return }
        finishSession()
        if kind(of: url) == .export {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        }
    }

    nonisolated private static func reclaimExpiredExports() {
        let files = FileManager.default
        let root = session.appendingPathComponent(Kind.export.rawValue)
        guard let folders = try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return }
        for folder in folders {
            guard let urls = try? files.contentsOfDirectory(at: folder,
                includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]) else { continue }
            for url in urls {
                guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                      let modified = values.contentModificationDate, let size = values.fileSize,
                      Date().timeIntervalSince(modified) >= 24 * 60 * 60 else { continue }
                if (try? files.removeItem(at: url)) != nil { exports.bytes = max(0, exports.bytes - size) }
            }
        }
    }

    nonisolated static func canonicalPath(_ url: URL) -> String {
        var existing = url.standardizedFileURL
        var missing: [String] = []
        while !FileManager.default.fileExists(atPath: existing.path), existing.path != "/" {
            missing.append(existing.lastPathComponent)
            existing.deleteLastPathComponent()
        }
        return missing.reversed().reduce(existing.resolvingSymlinksInPath()) {
            $0.appendingPathComponent($1)
        }.standardizedFileURL.path
    }

    nonisolated static func isInside(_ url: URL, root: URL) -> Bool {
        let path = canonicalPath(url).precomposedStringWithCanonicalMapping.lowercased()
        let base = canonicalPath(root).precomposedStringWithCanonicalMapping.lowercased()
        return path == base || path.hasPrefix(base == "/" ? "/" : base + "/")
    }

    nonisolated static func validateDestination(_ target: URL, for source: URL) throws {
        guard !isInside(target, root: source) else { throw CocoaError(.fileWriteInvalidFileName) }
    }

    nonisolated static func isPrintSpoolPDF(_ url: URL) -> Bool {
        guard ShelfItem.isLocalFileURL(url), url.pathExtension.lowercased() == "pdf" else { return false }
        let path = url.resolvingSymlinksInPath().pathComponents
        guard path.starts(with: ["/", "private", "var", "folders"]), path.count == 9, path[6] == "T" else {
            return false
        }
        return path[7].hasPrefix("printing.")
    }

    nonisolated static func retainPrintedPDF(_ url: URL) throws -> URL {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw CocoaError(.fileReadUnsupportedScheme) }
        return try keepFile(url, in: session.appendingPathComponent(Kind.imported.rawValue, isDirectory: true))
    }

    nonisolated static func keepFile(_ source: URL, in parent: URL = managed) throws -> URL {
        try validateDestination(parent, for: source)
        let folder = try makeOwnedDirectory(in: parent)
        let target = folder.appendingPathComponent(source.lastPathComponent)
        do {
            try FileManager.default.copyItem(at: source, to: target)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
            return target
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    nonisolated static func makeOwnedDirectory(in parent: URL) throws -> URL {
        let files = FileManager.default
        try files.createDirectory(at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let folder = parent.appendingPathComponent(UUID().uuidString, isDirectory: true)
        guard mkdir(folder.path, 0o700) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        return folder
    }

    nonisolated static func createZIP(from sources: [URL], in parent: URL = session.appendingPathComponent("archive"), context: ActionContext? = nil) throws -> URL {
        let files = FileManager.default
        for source in sources { try validateDestination(parent, for: source) }
        let folder = try makeOwnedDirectory(in: parent)
        let contents = folder.appendingPathComponent("Contents", isDirectory: true)
        let archive = folder.appendingPathComponent("Archive.zip")
        do {
            try files.createDirectory(at: contents, withIntermediateDirectories: false)
            defer { try? files.removeItem(at: contents) }
            var usedNames = Set<String>()
            for (index, source) in sources.enumerated() {
                try Task.checkCancellation()
                context?.update(sources.count == 1 ? nil : Double(index) / Double(sources.count), String(localized: "operations.preparing", defaultValue: "Preparing files…"))
                let accessing = source.startAccessingSecurityScopedResource()
                defer { if accessing { source.stopAccessingSecurityScopedResource() } }
                let original = source.lastPathComponent
                guard !original.isEmpty, original != ".", original != "..", !original.contains("/") else {
                    throw CocoaError(.fileReadInvalidFileName)
                }
                let ext = (original as NSString).pathExtension
                let stem = (original as NSString).deletingPathExtension
                var name = original
                var suffix = 2
                while !usedNames.insert(name.precomposedStringWithCanonicalMapping.lowercased()).inserted {
                    name = "\(stem) \(suffix)" + (ext.isEmpty ? "" : ".\(ext)")
                    suffix += 1
                }
                try files.copyItem(at: source, to: contents.appendingPathComponent(name))
            }
            try Task.checkCancellation()
            context?.update(nil, String(localized: "operations.compressing", defaultValue: "Compressing…"))
            let zipper = Process()
            zipper.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            zipper.arguments = ["-c", "-k", "--norsrc", contents.path, archive.path]
            zipper.standardError = FileHandle.nullDevice
            try zipper.run()
            while zipper.isRunning {
                if Task.isCancelled {
                    zipper.terminate()
                    zipper.waitUntilExit()
                    throw CancellationError()
                }
                Thread.sleep(forTimeInterval: 0.05)
            }
            zipper.waitUntilExit()
            guard zipper.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
            try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: archive.path)
            return archive
        } catch {
            try? files.removeItem(at: folder)
            throw error
        }
    }
}

nonisolated struct ShelfFileTransfer: Sendable {
    enum Operation: Sendable {
        case copy, move
    }

    let source: URL
    let identity: ShelfItem.FileIdentity
    let operation: Operation

    func perform(to directory: URL, using files: FileManager = .default) throws -> URL {
        guard ShelfItem.FileIdentity(source) == identity else { throw CocoaError(.fileReadNoSuchFile) }
        let target = directory.appendingPathComponent(source.lastPathComponent)
        try PlupoTemporaryFiles.validateDestination(target, for: source)
        switch operation {
        case .copy: try files.copyItem(at: source, to: target)
        case .move: try files.moveItem(at: source, to: target)
        }
        return target
    }
}
