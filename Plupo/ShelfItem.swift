import AppKit
import ImageIO
import UniformTypeIdentifiers

nonisolated enum FileBookmarkAccess {
    case unscoped, readOnly, readWrite

    func bookmark(for url: URL) throws -> Data {
        let options: URL.BookmarkCreationOptions = switch self {
        case .unscoped: []
        case .readOnly: [.withSecurityScope, .securityScopeAllowOnlyReadAccess]
        case .readWrite: .withSecurityScope
        }
        return try url.bookmarkData(options: options)
    }

    func resolve(_ data: Data, withoutMounting: Bool = true) throws -> Resolution {
        var options: URL.BookmarkResolutionOptions = .withoutUI
        if withoutMounting { options.insert(.withoutMounting) }
        if self != .unscoped { options.insert(.withSecurityScope) }
        var stale = false
        let url = try URL(resolvingBookmarkData: data, options: options, relativeTo: nil, bookmarkDataIsStale: &stale)
        guard ShelfItem.isLocalFileURL(url) else { throw CocoaError(.fileReadUnsupportedScheme) }
        return Resolution(url: url, isStale: stale)
    }

    struct Resolution {
        let url: URL
        let isStale: Bool
    }
}

final class ScopedFileAccess {
    private struct Lease { weak var owner: ScopedFileAccess? }
    private static var active: [Lease] = []
    private let paths: Set<String>
    static func uses(_ path: String) -> Bool { active.contains { $0.owner?.paths.contains(path) == true } }
    private let urls: [URL]

    init(_ urls: [URL]) {
        self.urls = Set(urls).filter { $0.startAccessingSecurityScopedResource() }
        paths = Set(urls.filter(\.isFileURL).map { $0.standardizedFileURL.resolvingSymlinksInPath().path })
        Self.active.removeAll { $0.owner == nil }
        Self.active.append(Lease(owner: self))
    }

    deinit {
        urls.forEach { $0.stopAccessingSecurityScopedResource() }
    }
}

nonisolated struct ShelfItem: Identifiable, Sendable {
    nonisolated static func importableImageSource(_ data: Data) -> CGImageSource? {
        guard data.count <= PlupoTemporaryFiles.maximumImportBytes,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 25_000_000 / height else { return nil }
        return source
    }

    nonisolated struct FileIdentity: Hashable, Codable, Sendable {
        let path: String
        let device: Int32
        let inode: UInt64
        let birthSeconds: Int
        let birthNanoseconds: Int
        let volumeUUID: String?

        func identifiesSameObject(as other: Self) -> Bool {
            let sameVolume = volumeUUID.map { $0 == other.volumeUUID } ?? (device == other.device)
            return sameVolume && inode == other.inode && birthSeconds == other.birthSeconds
                && birthNanoseconds == other.birthNanoseconds
        }

        init?(_ url: URL) {
            let entry = url.deletingLastPathComponent().resolvingSymlinksInPath()
                .appendingPathComponent(url.lastPathComponent).standardizedFileURL
            var info = stat()
            guard lstat(entry.path, &info) == 0 else { return nil }
            path = entry.path
            device = info.st_dev
            inode = info.st_ino
            birthSeconds = info.st_birthtimespec.tv_sec
            birthNanoseconds = info.st_birthtimespec.tv_nsec
            volumeUUID = (try? entry.resourceValues(forKeys: [.volumeUUIDStringKey]))?.volumeUUIDString
        }
    }

    enum Content: Sendable {
        case file(URL)
        case unavailableFile(bookmark: Data?, scoped: Bool, name: String)
        case text(String)
        case link(URL, title: String?)
        case image(Data, name: String)
    }

    static func isInTrash(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.pathComponents
        if let trash = try? FileManager.default.url(for: .trashDirectory, in: .userDomainMask,
                                                     appropriateFor: url, create: false) {
            let root = trash.standardizedFileURL.pathComponents
            if path.count > root.count && path.starts(with: root) { return true }
        }
        if let index = path.firstIndex(of: ".Trashes"), path.count > index + 2 {
            return path[index + 1] == String(getuid())
        }
        return false
    }

    var isHistoryFile: Bool {
        switch content {
        case .file, .image: true
        default: false
        }
    }

    var isInTrash: Bool {
        if case .file(let url) = content { return Self.isInTrash(url) }
        return false
    }

    let id: UUID
    let content: Content
    var addedAt: Date?
    var isLocked = false
    var groupID: UUID?
    let title: String
    let subtitle: String
    // A replacement gets a new thumbnail key even when it preserves the card ID.
    let thumbnailID = UUID()
    let byteCount: Int?
    let fileIdentity: FileIdentity?
    private let imageExportFilename: String?

    init(id: UUID = UUID(), content: Content) {
        self.id = id
        let imageSource: CGImageSource?
        if case .image(let data, let proposedName) = content {
            imageSource = Self.importableImageSource(data)
            imageExportFilename = Self.imageFilename(proposedName, source: imageSource)
            self.content = .image(data, name: imageExportFilename ?? "Image")
        } else {
            imageSource = nil
            imageExportFilename = nil
            self.content = content
        }
        if case .file(let url) = content {
            fileIdentity = FileIdentity(url)
        } else {
            fileIdentity = nil
        }
        switch self.content {
        case .file(let url):
            title = url.lastPathComponent
            // Metadata is a snapshot at drop time; rendering never reads the file again.
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
            let size = values?.isDirectory == true ? nil : values?.fileSize
            byteCount = size
            switch PlupoTemporaryFiles.kind(of: url) {
            case .imported: subtitle = String(localized: "files.temporary.imported", defaultValue: "Temporary import")
            case .archive: subtitle = String(localized: "files.temporary.archive", defaultValue: "Temporary ZIP")
            case .managed: subtitle = String(localized: "files.managed", defaultValue: "Saved in Plupo")
            case .original, .export:
                subtitle = size.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? String(localized: "files.local", defaultValue: "Local File")
            }
        case .unavailableFile(_, _, let name):
            title = name
            subtitle = String(localized: "files.unavailable", defaultValue: "File unavailable")
            byteCount = nil
        case .text(let text):
            byteCount = text.utf8.count
            let firstLine = text.prefix(while: { !$0.isNewline })
            title = firstLine.count > 30 ? String(firstLine.prefix(30)) + "…" : String(firstLine)
            subtitle = String(localized: "shelf.text.characterCount", defaultValue: "\(text.count) characters")
        case .link(let url, let name):
            byteCount = nil
            title = Self.isWebLink(url) ? name ?? url.absoluteString : url.absoluteString
            subtitle = url.host ?? String(localized: "shelf.content.link", defaultValue: "Link")
        case .image(let data, let name):
            byteCount = data.count
            title = name
            let source = imageSource
            let properties = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] }
            if let width = properties?[kCGImagePropertyPixelWidth] as? Int,
               let height = properties?[kCGImagePropertyPixelHeight] as? Int {
                subtitle = "\(width) × \(height)"
            } else {
                subtitle = String(localized: "shelf.content.image", defaultValue: "Image")
            }
        }
    }

    private static func imageFilename(_ proposedName: String, source: CGImageSource?) -> String? {
        guard let source, let identifier = CGImageSourceGetType(source),
              let type = UTType(identifier as String), type.conforms(to: .image),
              let canonical = type.preferredFilenameExtension else { return nil }
        let leaf = (proposedName.replacingOccurrences(of: "\\", with: "/") as NSString).lastPathComponent
        let clean = String(leaf.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) && $0.properties.generalCategory != .format
        }).trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        let filename = clean as NSString
        let proposedExtension = filename.pathExtension
        let extensions = type.tags[.filenameExtension] ?? []
        let suffix = extensions.contains(proposedExtension.lowercased()) || proposedExtension.lowercased() == canonical
            ? proposedExtension : canonical
        let stem = (proposedExtension.isEmpty ? clean : filename.deletingPathExtension)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        // Use a byte limit so multibyte names also fit conservative filesystem limits.
        var bounded = ""
        let budget = 120 - suffix.utf8.count - 1
        for character in stem {
            if bounded.utf8.count + String(character).utf8.count > budget { break }
            bounded.append(character)
        }
        return (bounded.isEmpty ? "Image" : bounded) + "." + suffix
    }

    func relocated(to url: URL) -> ShelfItem {
        replacingContent(with: .file(url))
    }

    func replacingContent(with content: Content) -> ShelfItem {
        var item = ShelfItem(id: id, content: content)
        item.addedAt = addedAt
        item.isLocked = isLocked
        item.groupID = groupID
        return item
    }

    var sortType: String {
        switch content {
        case .file(let url):
            if url.hasDirectoryPath { return "Folder" }
            return url.pathExtension.isEmpty ? "File" : url.pathExtension.lowercased()
        case .unavailableFile: return "File"
        case .text: return "Text"
        case .link: return "Link"
        case .image: return "Image"
        }
    }

    nonisolated enum ExportSource: Sendable {
        case file(URL, FileIdentity)
        case link(URL, UUID)
        case text(String, UUID)
        case image(Data, UUID, String)

        func prepare(forArchive: Bool = false) throws -> URL {
            let result: URL?
            switch self {
            case .file(let url, let identity):
                let accessing = url.startAccessingSecurityScopedResource()
                defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                guard FileIdentity(url) == identity else { throw CocoaError(.fileReadNoSuchFile) }
                PlupoTemporaryFiles.retainForHandoff(url)
                return url
            case .link(let link, let id):
                if forArchive {
                    if ShelfItem.isWebLink(link) {
                        let data = try PropertyListSerialization.data(fromPropertyList: ["URL": link.absoluteString],
                                                                      format: .xml, options: 0)
                        result = PlupoTemporaryFiles.writeExport(data, itemID: id, fileName: "Link.webloc")
                    } else {
                        result = PlupoTemporaryFiles.writeExport(Data(link.absoluteString.utf8), itemID: id, fileName: "Link.txt")
                    }
                } else {
                    result = ShelfItem.isWebLink(link) ? link : nil
                }
            case .text(let text, let id):
                result = PlupoTemporaryFiles.writeExport(Data(text.utf8), itemID: id, fileName: "Snippet.txt")
            case .image(let data, let id, let name):
                result = PlupoTemporaryFiles.writeExport(data, itemID: id, fileName: name)
            }
            guard let result else { throw CocoaError(.fileWriteUnknown) }
            return result
        }
    }

    var exportSource: ExportSource? {
        switch content {
        case .file(let url): return fileIdentity.map { .file(url, $0) }
        case .link(let url, _): return .link(url, id)
        case .unavailableFile: return nil
        case .text(let text): return .text(text, id)
        case .image(let data, _): return imageExportFilename.map { .image(data, id, $0) }
        }
    }

    var exportURL: URL? {
        guard let url = try? exportSource?.prepare() else { return nil }
        PlupoTemporaryFiles.handedOff(url)
        return url
    }

    func matchesFile(at url: URL) -> Bool {
        guard let fileIdentity else { return false }
        return FileIdentity(url) == fileIdentity
    }

    nonisolated static func isLocalFileURL(_ url: URL) -> Bool {
        guard url.isFileURL, let parts = URLComponents(url: url, resolvingAgainstBaseURL: true),
              parts.user == nil, parts.password == nil, parts.port == nil,
              parts.path.hasPrefix("/"), !parts.path.hasPrefix("//") else { return false }
        let host = parts.host?.lowercased() ?? ""
        return host.isEmpty || host == "localhost"
    }

    nonisolated static func isWebLink(_ url: URL) -> Bool {
        let scheme = url.scheme?.lowercased()
        return scheme == "http" || scheme == "https"
    }

    @MainActor func pasteboardWriter() -> NSPasteboardWriting? {
        switch content {
        case .link(let url, _) where !Self.isWebLink(url):
            return url.absoluteString as NSString
        case .text(let text):
            let item = NSPasteboardItem()
            item.setString(text, forType: .string)
            if let url = exportURL { item.setString(url.absoluteString, forType: .fileURL) }
            return item
        default:
            return exportURL.map { $0 as NSURL }
        }
    }
}
