import Foundation

// Exports must outlive the drag session: destinations may read them asynchronously.
enum PlupoTemporaryFiles {
    static let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Plupo-DragExports", isDirectory: true)

    static func writeExport(_ data: Data, itemID: UUID, fileName: String) -> URL? {
        let folder = directory.appendingPathComponent(itemID.uuidString, isDirectory: true)
        let name = (fileName as NSString).lastPathComponent
        let safeName = name.isEmpty || name == "." || name == ".." ? "Export" : name
        let url = folder.appendingPathComponent(safeName)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return url
        } catch { return nil }
    }

    static func copyImport(_ source: URL) -> URL? {
        let folder = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let destination = folder.appendingPathComponent(source.lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try FileManager.default.copyItem(at: source, to: destination)
            return destination
        } catch {
            try? FileManager.default.removeItem(at: folder)
            return nil
        }
    }

    static func cleanup() {
        try? FileManager.default.removeItem(at: directory)
    }

    nonisolated static func createZIP(from sources: [URL], in folder: URL) throws -> URL {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true,
                                  attributes: [.posixPermissions: 0o700])
        let contents = folder.appendingPathComponent("Contents", isDirectory: true)
        let archive = folder.appendingPathComponent("Archive.zip")
        do {
            try files.createDirectory(at: contents, withIntermediateDirectories: false)
            defer { try? files.removeItem(at: contents) }
            var usedNames = Set<String>()
            for source in sources {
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
            let zipper = Process()
            zipper.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            zipper.arguments = ["-c", "-k", "--norsrc", contents.path, archive.path]
            zipper.standardError = FileHandle.nullDevice
            try zipper.run()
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
