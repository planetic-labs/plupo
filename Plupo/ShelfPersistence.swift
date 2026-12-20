import AppKit
import Combine
import CryptoKit

final class ShelfPersistence: ObservableObject {
    enum LoadResult: Equatable {
        case missing, loaded, partial, failed
    }

    private nonisolated struct Snapshot: Codable, Equatable {
        var version: Int? = 2
        let items: [Entry]
        let stacks: [ShelfViewModel.Stack]
    }

    private nonisolated struct Entry: Codable, Equatable {
        enum Content: Codable, Equatable {
            case file(bookmark: Data, scoped: Bool)
            case unlocatedFile
            case text(String)
            case link(URL, title: String?)
            case image(Data, name: String)
            case storedImage(digest: String, name: String)
        }

        let id: UUID
        let isLocked: Bool
        var content: Content
        var name: String?
        // Multi-card groups still use the original stacks format.
        var singletonGroupID: UUID?
        var fileIdentity: ShelfItem.FileIdentity?
        var addedAt: Date?

        var containsInlineContent: Bool {
            switch content {
            case .file, .unlocatedFile: return false
            default: return true
            }
        }
    }

    private struct FileBookmark {
        let url: URL?
        let content: Entry.Content
        let name: String?
        var identity: ShelfItem.FileIdentity? = nil
    }

    private nonisolated final class DiskStore: @unchecked Sendable {
        let queue = DispatchQueue(label: "org.plupo.shelf-persistence", qos: .utility)
        let location: URL
        // Mutable state belongs exclusively to queue.
        var lastWritten: Snapshot?
        var writtenImages: [UUID: (data: Data, digest: String)] = [:]

        init(location: URL) { self.location = location }

        static func digest(of data: Data) -> String {
            SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }

        var imageDirectory: URL {
            location.deletingLastPathComponent().appendingPathComponent(".\(location.lastPathComponent).images", isDirectory: true)
        }

        func imageURL(_ digest: String) -> URL {
            imageDirectory.appendingPathComponent(digest)
        }

        func removeIfPresent(_ url: URL) throws {
            do { try FileManager.default.removeItem(at: url) }
            catch let error as CocoaError where error.code == .fileNoSuchFile { }
        }

        func withFileLock<T>(creatingParent: Bool = false, perform: () throws -> T) throws -> T {
            let parent = location.deletingLastPathComponent()
            if creatingParent {
                try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
            }
            let lock = parent.appendingPathComponent(".\(location.lastPathComponent).lock")
            let descriptor = open(lock.path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
            if descriptor < 0 && errno == ENOENT { throw CocoaError(.fileReadNoSuchFile) }
            guard descriptor >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
            defer { Darwin.close(descriptor) }
            guard flock(descriptor, LOCK_EX) == 0 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
            return try perform()
        }

        func write(_ snapshot: Snapshot) throws {
            try withFileLock(creatingParent: true) { try writeLocked(snapshot) }
        }

        private func writeLocked(_ snapshot: Snapshot) throws {
            _ = try ShelfPersistence.membership(in: snapshot)
            let files = FileManager.default
            var images: [UUID: (data: Data, digest: String)] = [:]
            var entries = snapshot.items
            for index in entries.indices {
                guard case .image(let data, let name) = entries[index].content else { continue }
                let id = entries[index].id
                let digest: String
                if let previous = writtenImages[id], previous.data == data {
                    digest = previous.digest
                } else {
                    digest = Self.digest(of: data)
                }
                images[id] = (data, digest)
                let url = imageURL(digest)
                if !files.fileExists(atPath: url.path) {
                    try files.createDirectory(at: imageDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                    try writePrivateFile(data, to: url)
                }
                entries[index].content = .storedImage(digest: digest, name: name)
            }
            let index = Snapshot(items: entries, stacks: snapshot.stacks)
            if index != lastWritten {
                try writePrivateFile(PropertyListEncoder().encode(index), to: location)
                lastWritten = index
            } else {
                // A different instance may have changed the index since the last write.
                let current = try PropertyListDecoder().decode(Snapshot.self, from: Data(contentsOf: location))
                guard current == index else { return }
            }
            writtenImages = images
            try removeUnreferencedImages()
        }

        func removeUnreferencedImages() throws {
            let files = FileManager.default
            let liveDigests = Set(writtenImages.values.map(\.digest))
            if liveDigests.isEmpty {
                try removeIfPresent(imageDirectory)
            } else {
                for url in try files.contentsOfDirectory(at: imageDirectory, includingPropertiesForKeys: nil)
                where !liveDigests.contains(url.lastPathComponent) {
                    try files.removeItem(at: url)
                }
            }
        }

        func writePrivateFile(_ data: Data, to destination: URL) throws {
            let files = FileManager.default
            let parent = location.deletingLastPathComponent()
            try files.createDirectory(at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let staging = parent.appendingPathComponent(stagingPrefix + UUID().uuidString, isDirectory: true)
            try files.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? files.removeItem(at: staging) }
            let temporary = staging.appendingPathComponent(destination.lastPathComponent)
            try data.write(to: temporary, options: .withoutOverwriting)
            try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path)
            guard rename(temporary.path, destination.path) == 0 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
            try verifyPrivatePermissions(at: destination)
        }

        var stagingPrefix: String { ".\(location.lastPathComponent).write-" }

        func removeAbandonedWrites() throws {
            let files = FileManager.default
            let siblings: [URL]
            do {
                siblings = try files.contentsOfDirectory(at: location.deletingLastPathComponent(), includingPropertiesForKeys: nil)
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                return
            }
            for sibling in siblings {
                let name = sibling.lastPathComponent
                if name.hasPrefix(stagingPrefix), UUID(uuidString: String(name.dropFirst(stagingPrefix.count))) != nil {
                    try files.removeItem(at: sibling)
                }
            }
        }

        func verifyPrivatePermissions(at url: URL) throws {
            let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
            guard permissions?.intValue == 0o600 else { throw CocoaError(.fileWriteNoPermission) }
        }
    }

    private let model: ShelfViewModel
    let location: URL
    private let defaults: UserDefaults
    private let preferenceKey = "rememberShelfBetweenLaunches"
    private let contentPreferenceKey = "saveShelfContentBetweenLaunches"
    private var scopes: [UUID: URL] = [:]
    private var bookmarks: [UUID: FileBookmark] = [:]
    private let disk: DiskStore
    private var legacyIDs = Set<UUID>()
    private var revision: UInt64 = 0
    private var needsSave = false
    private var subscription: AnyCancellable?
    private(set) var loadResult: LoadResult = .missing
    @Published private(set) var writeError: String?
    @Published private(set) var isEnabled: Bool
    @Published private(set) var saveInlineContent: Bool?
    @Published private(set) var hasLegacyContent = false
    var message: String? { model.persistenceMessage }

    init(model: ShelfViewModel,
         location: URL = URL.applicationSupportDirectory
            .appendingPathComponent("Plupo", isDirectory: true).appendingPathComponent("Shelf.plist"),
         defaults: UserDefaults = .standard) {
        self.model = model
        self.location = location
        disk = DiskStore(location: location)
        self.defaults = defaults
        isEnabled = defaults.object(forKey: preferenceKey) as? Bool ?? true
        saveInlineContent = defaults.object(forKey: contentPreferenceKey) as? Bool
        try? disk.withFileLock { try disk.removeAbandonedWrites() }
        if isEnabled { loadResult = restore() }
        updateMessage()
        model.onReconnectFile = { [weak self] id in self?.promptToReconnect(id) }
        model.onHistoryCleared = { [weak self] in self?.releaseUnusedScopes() }
        subscription = model.$contents
            .dropFirst()
            .handleEvents(receiveOutput: { [weak self] _ in self?.markDirty() })
            .debounce(for: .milliseconds(350), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                self?.saveInBackground()
                self?.releaseUnusedScopes()
            }
        save()
    }

    func setEnabled(_ enabled: Bool) throws {
        guard enabled != isEnabled else { return }
        if !enabled {
            revision += 1
            try disk.queue.sync {
                do {
                    try disk.withFileLock {
                        try disk.removeAbandonedWrites()
                        try disk.removeIfPresent(location)
                        try disk.removeIfPresent(disk.imageDirectory)
                    }
                } catch let error as CocoaError where error.code == .fileReadNoSuchFile { }
                disk.lastWritten = nil
                disk.writtenImages.removeAll()
            }
            defaults.set(false, forKey: preferenceKey)
            isEnabled = false
            legacyIDs.removeAll()
            hasLegacyContent = false
            loadResult = .missing
            writeError = nil
            needsSave = false
            updateMessage()
            return
        }
        // Check for an existing snapshot, including one placed here for recovery.
        loadResult = restore()
        defaults.set(true, forKey: preferenceKey)
        isEnabled = true
        needsSave = true
        updateMessage()
        save()
    }

    func setSaveInlineContent(_ enabled: Bool) {
        saveInlineContent = enabled
        defaults.set(enabled, forKey: contentPreferenceKey)
        needsSave = true
        save()
        if !enabled {
            do { try disk.withFileLock { try disk.removeAbandonedWrites() } }
            catch let error as CocoaError where error.code == .fileReadNoSuchFile { }
            catch {
                writeError = String(localized: "persistence.error.cleanup", defaultValue: "Could not remove temporary shelf data. \(error.localizedDescription)")
                updateMessage()
            }
        }
    }

    func retry() {
        guard isEnabled else { return }
        if loadResult == .failed {
            loadResult = restore()
            updateMessage()
        }
        save()
    }

    private func markDirty() {
        revision += 1
        needsSave = true
    }

    private func prepareSave() throws -> Snapshot? {
        guard isEnabled, needsSave, loadResult != .failed else { return nil }
        var entries = try model.items.compactMap { item -> Entry? in
            switch item.content {
            case .file, .unavailableFile: break
            default:
                guard saveInlineContent == true || (saveInlineContent == nil && legacyIDs.contains(item.id))
                else { return nil }
            }
            return try makeEntry(item)
        }
        let ids = Set(entries.map(\.id))
        let stacks = ShelfViewModel.Stack.visible(in: model.items.filter { ids.contains($0.id) })
        let visibleIDs = Set(stacks.map(\.id))
        for i in entries.indices {
            if let id = entries[i].singletonGroupID, visibleIDs.contains(id) {
                entries[i].singletonGroupID = nil
            }
        }
        return Snapshot(items: entries, stacks: stacks)
    }

    private func finishSave(_ snapshot: Snapshot?, result: Result<Void, Error>) {
        switch result {
        case .success:
            let inlineIDs = Set(snapshot?.items.filter(\.containsInlineContent).map(\.id) ?? [])
            legacyIDs = inlineIDs
            hasLegacyContent = saveInlineContent == nil && !inlineIDs.isEmpty
            needsSave = false
            writeError = nil
        case .failure(let error):
            writeError = String(localized: "persistence.error.save", defaultValue: "Could not save the shelf. \(error.localizedDescription)")
        }
        updateMessage()
    }

    private func saveInBackground() {
        do {
            guard let snapshot = try prepareSave() else { return }
            let submitted = revision
            let disk = self.disk
            disk.queue.async { [weak self] in
                let result = Result { try disk.write(snapshot) }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.revision == submitted else { return }
                    self.finishSave(snapshot, result: result)
                }
            }
        } catch {
            finishSave(nil, result: .failure(error))
        }
    }

    // Explicit saves and shutdown wait for pending writes. Routine saves never wait.
    func save() {
        revision += 1
        do {
            guard let snapshot = try prepareSave() else { disk.queue.sync {}; return }
            try disk.queue.sync { try disk.write(snapshot) }
            finishSave(snapshot, result: .success(()))
        } catch {
            finishSave(nil, result: .failure(error))
        }
    }

    func close() {
        subscription?.cancel()
        save()
        for url in scopes.values { url.stopAccessingSecurityScopedResource() }
        scopes.removeAll()
    }

    private func keepScope(_ url: URL, for id: UUID) {
        scopes.updateValue(url, forKey: id)?.stopAccessingSecurityScopedResource()
    }

    private func releaseUnusedScopes() {
        let unused = Set(scopes.keys).subtracting(model.fileIDsNeedingAccess)
        for id in unused { scopes.removeValue(forKey: id)?.stopAccessingSecurityScopedResource() }
    }

    func retainReadAccess(to destinations: Set<URL>) {
        for item in model.cardsNeedingAccess {
            guard case .file(let url) = item.content, destinations.contains(url),
                  let content = try? Self.makeBookmark(for: url),
                  case .file(let data, let scoped) = content else { continue }
            if scoped {
                _ = resolveFile(data, scoped: true, id: item.id, identity: item.fileIdentity)
            }
            bookmarks[item.id] = FileBookmark(url: url, content: content, name: item.title, identity: item.fileIdentity)
        }
    }

    private func updateMessage() {
        if loadResult == .failed {
            model.persistenceMessage = String(localized: "persistence.error.read", defaultValue: "The saved shelf could not be read. Saving is paused. Open Saved Shelf Recovery in Preferences → General → Application Data → Manage….")
        } else {
            model.persistenceMessage = writeError
        }
    }

    private func makeEntry(_ item: ShelfItem) throws -> Entry? {
        let content: Entry.Content
        var name: String?
        switch item.content {
        case .file(let url):
            switch PlupoTemporaryFiles.kind(of: url) {
            case .imported, .archive, .export: return nil
            case .original, .managed: break
            }
            if let original = bookmarks[item.id], original.url == url, original.identity == item.fileIdentity {
                content = original.content
                name = original.name
            } else {
                content = item.matchesFile(at: url) ? try Self.makeBookmark(for: url) : .unlocatedFile
                name = item.title
                bookmarks[item.id] = FileBookmark(url: url, content: content, name: name, identity: item.fileIdentity)
            }
        case .unavailableFile(let bookmark, let scoped, let title):
            content = bookmark.map { .file(bookmark: $0, scoped: scoped) } ?? .unlocatedFile
            if let original = bookmarks[item.id] {
                name = original.name
            } else {
                name = title
            }
        case .text(let text): content = .text(text)
        case .link(let url, let title): content = .link(url, title: title)
        case .image(let data, let title): content = .image(data, name: title)
        }
        return Entry(id: item.id, isLocked: item.isLocked, content: content, name: name, singletonGroupID: item.groupID,
                     fileIdentity: item.fileIdentity ?? bookmarks[item.id]?.identity, addedAt: item.addedAt)
    }

    private static func makeBookmark(for url: URL) throws -> Entry.Content {
        if let bookmark = try? FileBookmarkAccess.readOnly.bookmark(for: url) {
            return .file(bookmark: bookmark, scoped: true)
        }
        return .file(bookmark: try FileBookmarkAccess.unscoped.bookmark(for: url), scoped: false)
    }

    // Reject ambiguous identities before writing or restoring. Older shelves could
    // contain references to unsaved temporary files, so ignore absent members.
    nonisolated private static func membership(in snapshot: Snapshot) throws -> [UUID: UUID] {
        let itemIDs = Set(snapshot.items.map(\.id))
        guard snapshot.version == nil || snapshot.version == 1 || snapshot.version == 2,
              itemIDs.count == snapshot.items.count else { throw CocoaError(.fileReadCorruptFile) }
        var reserved = itemIDs
        var membership: [UUID: UUID] = [:]
        for entry in snapshot.items {
            if let id = entry.singletonGroupID {
                guard reserved.insert(id).inserted else { throw CocoaError(.fileReadCorruptFile) }
                membership[entry.id] = id
            }
        }
        for stack in snapshot.stacks {
            guard reserved.insert(stack.id).inserted else { throw CocoaError(.fileReadCorruptFile) }
            for member in stack.members where itemIDs.contains(member) {
                guard membership.updateValue(stack.id, forKey: member) == nil else {
                    throw CocoaError(.fileReadCorruptFile)
                }
            }
        }
        return membership
    }

    private func restore() -> LoadResult {
        let snapshot: Snapshot
        let imageData: [UUID: (data: Data, digest: String)]
        let membership: [UUID: UUID]
        do {
            let loaded = try disk.withFileLock {
                let bytes = try Data(contentsOf: location)
                let snapshot = try PropertyListDecoder().decode(Snapshot.self, from: bytes)
                let membership = try Self.membership(in: snapshot)
                var images: [UUID: (data: Data, digest: String)] = [:]
                for entry in snapshot.items {
                    guard case .storedImage(let digest, _) = entry.content else { continue }
                    guard snapshot.version == 2, digest.utf8.count == 64,
                          digest.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
                    else { throw CocoaError(.fileReadCorruptFile) }
                    let url = disk.imageURL(digest)
                    guard (try? disk.verifyPrivatePermissions(at: url)) != nil,
                          let data = try? Data(contentsOf: url), DiskStore.digest(of: data) == digest
                    else { throw CocoaError(.fileReadCorruptFile) }
                    images[entry.id] = (data, digest)
                }
                return (snapshot, images, membership)
            }
            (snapshot, imageData, membership) = loaded
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            disk.queue.sync {
                disk.lastWritten = nil
                disk.writtenImages.removeAll()
            }
            legacyIDs.removeAll()
            return .missing
        } catch {
            return .failed
        }

        let reserved = model.reservedIDs
        do {
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: location.path)
            try disk.verifyPrivatePermissions(at: location)
        } catch {
            writeError = String(localized: "persistence.error.permissions", defaultValue: "Could not restrict access to the saved shelf. \(error.localizedDescription)")
        }
        legacyIDs = Set(snapshot.items.filter(\.containsInlineContent).map(\.id))
        let hasInlineContent = !legacyIDs.isEmpty
        hasLegacyContent = saveInlineContent == nil && hasInlineContent
        if saveInlineContent == false && hasInlineContent { needsSave = true }
        let entries = snapshot.items.filter {
            (saveInlineContent != false || !$0.containsInlineContent) && !reserved.contains($0.id)
        }
        var partial = false
        let items = entries.map { entry in
            let content: ShelfItem.Content
            switch entry.content {
            case .file(let bookmark, let scoped):
                let resolved = resolveFile(bookmark, scoped: scoped, id: entry.id, identity: entry.fileIdentity)
                bookmarks[entry.id] = FileBookmark(url: resolved.url, content: resolved.refreshed ?? entry.content,
                                                   name: entry.name, identity: entry.fileIdentity)
                if let url = resolved.url {
                    content = .file(url)
                } else {
                    partial = true
                    content = .unavailableFile(bookmark: bookmark, scoped: scoped,
                                               name: entry.name ?? resolved.name ?? String(localized: "files.unavailableName", defaultValue: "Unavailable File"))
                }
            case .text(let text): content = .text(text)
            case .unlocatedFile:
                partial = true
                content = .unavailableFile(bookmark: nil, scoped: false, name: entry.name ?? String(localized: "files.unavailableName", defaultValue: "Unavailable File"))
            case .link(let url, let title): content = .link(url, title: title)
            case .image(let data, let name): content = .image(data, name: name)
            case .storedImage(_, let name):
                guard let image = imageData[entry.id] else { preconditionFailure("Validated image is missing") }
                content = .image(image.data, name: name)
            }
            var item = ShelfItem(id: entry.id, content: content)
            item.addedAt = entry.addedAt
            item.isLocked = entry.isLocked
            item.groupID = membership[entry.id]
            return item
        }
        disk.queue.sync {
            disk.lastWritten = snapshot
            disk.writtenImages = imageData
        }
        model.restoreSavedItems(items)
        return partial ? .partial : .loaded
    }

    private func resolveFile(_ bookmark: Data, scoped: Bool, id: UUID,
                             identity: ShelfItem.FileIdentity? = nil) -> (url: URL?, name: String?, refreshed: Entry.Content?) {
        let mode: FileBookmarkAccess = scoped ? .readOnly : .unscoped
        guard let resolved = try? mode.resolve(bookmark) else { return (nil, nil, nil) }
        let url = resolved.url
        let hasScope = scoped && url.startAccessingSecurityScopedResource()
        let matches = identity.map { expected in
            ShelfItem.FileIdentity(url).map { expected.identifiesSameObject(as: $0) } ?? false
        } ?? true
        guard matches, FileManager.default.isReadableFile(atPath: url.path) else {
            if hasScope { url.stopAccessingSecurityScopedResource() }
            return (nil, url.lastPathComponent, nil)
        }
        if hasScope { keepScope(url, for: id) }
        let refreshed = resolved.isStale ? try? Self.makeBookmark(for: url) : nil
        if refreshed != nil { needsSave = true }
        return (url, url.lastPathComponent, refreshed)
    }

    @discardableResult
    func reconnect(_ id: UUID) -> Bool {
        guard let item = model.items.first(where: { $0.id == id }),
              case .unavailableFile(let bookmark, let scoped, _) = item.content,
              let bookmark else { return false }
        let original = bookmarks[id]
        let resolved = resolveFile(bookmark, scoped: scoped, id: id, identity: original?.identity)
        guard let url = resolved.url else { return false }
        bookmarks[id] = FileBookmark(url: url, content: resolved.refreshed ?? .file(bookmark: bookmark, scoped: scoped), name: original?.name,
                                     identity: original?.identity)
        model.reconnectFile(id, to: url)
        return true
    }

    private func promptToReconnect(_ id: UUID) {
        guard !reconnect(id) else { return }
        let picker = NSOpenPanel()
        picker.title = String(localized: "files.reconnect.title", defaultValue: "Reconnect File")
        picker.message = String(localized: "files.reconnect.help", defaultValue: "Reconnect the original drive and try again, or choose the file to attach to this card.")
        picker.canChooseFiles = true
        picker.canChooseDirectories = true
        picker.prompt = String(localized: "files.reconnect.confirm", defaultValue: "Reconnect")
        guard picker.runModal() == .OK, let url = picker.url else { return }
        do {
            try reconnect(id, choosing: url)
        } catch {
            let alert = NSAlert(error: error)
            alert.messageText = String(localized: "files.reconnect.error", defaultValue: "Could not reconnect the file")
            alert.runModal()
        }
    }

    func reconnect(_ id: UUID, choosing url: URL) throws {
        guard let item = model.items.first(where: { $0.id == id }),
              case .unavailableFile = item.content else { return }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard FileManager.default.isReadableFile(atPath: url.path) else { throw CocoaError(.fileReadNoPermission) }
        let content = try Self.makeBookmark(for: url)
        if case .file(let data, true) = content {
            _ = resolveFile(data, scoped: true, id: id)
        }
        bookmarks[id] = FileBookmark(url: url, content: content, name: url.lastPathComponent)
        model.reconnectFile(id, to: url)
    }
}
