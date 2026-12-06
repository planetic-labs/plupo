import AppKit
import Combine

final class ShelfPersistence: ObservableObject {
    enum LoadResult: Equatable {
        case missing, loaded, partial, failed
    }

    private struct Snapshot: Codable, Equatable {
        var version: Int? = 1
        let items: [Entry]
        let stacks: [ShelfViewModel.Stack]
    }

    private struct Entry: Codable, Equatable {
        enum Content: Codable, Equatable {
            case file(bookmark: Data, scoped: Bool)
            case text(String)
            case link(URL, title: String?)
            case image(Data, name: String)
        }

        let id: UUID
        let isLocked: Bool
        let content: Content
        var name: String?

        var containsInlineContent: Bool {
            if case .file = content { return false }
            return true
        }
    }

    private struct FileBookmark {
        let url: URL?
        let content: Entry.Content
        let name: String?
    }

    private let model: ShelfViewModel
    let location: URL
    private let defaults: UserDefaults
    private let preferenceKey = "rememberShelfBetweenLaunches"
    private let contentPreferenceKey = "saveShelfContentBetweenLaunches"
    private var scopes: [URL] = []
    private var bookmarks: [UUID: FileBookmark] = [:]
    private var lastSaved: Snapshot?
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
        self.defaults = defaults
        isEnabled = defaults.object(forKey: preferenceKey) as? Bool ?? true
        saveInlineContent = defaults.object(forKey: contentPreferenceKey) as? Bool
        try? removeAbandonedWrites()
        if isEnabled { loadResult = restore() }
        updateMessage()
        model.onReconnectFile = { [weak self] id in self?.promptToReconnect(id) }
        subscription = model.$items.combineLatest(model.$stacks)
            .dropFirst()
            .handleEvents(receiveOutput: { [weak self] _ in self?.needsSave = true })
            .debounce(for: .milliseconds(350), scheduler: RunLoop.main)
            .sink { [weak self] _, _ in self?.save() }
        save()
    }

    func setEnabled(_ enabled: Bool) throws {
        guard enabled != isEnabled else { return }
        if !enabled {
            try removeAbandonedWrites()
            do { try FileManager.default.removeItem(at: location) }
            catch let error as CocoaError where error.code == .fileNoSuchFile { }
            defaults.set(false, forKey: preferenceKey)
            isEnabled = false
            lastSaved = nil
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
            do { try removeAbandonedWrites() }
            catch {
                writeError = "Could not remove temporary shelf data. \(error.localizedDescription)"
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

    // All reads, writes and preference changes are serialized on the main actor.
    func save() {
        guard isEnabled, needsSave, loadResult != .failed else { return }
        do {
            let legacyIDs = Set((lastSaved?.items ?? []).filter(\.containsInlineContent).map(\.id))
            let entries = try model.items.compactMap { item -> Entry? in
                switch item.content {
                case .file, .unavailableFile: break
                default:
                    guard saveInlineContent == true || (saveInlineContent == nil && legacyIDs.contains(item.id))
                    else { return nil }
                }
                return try makeEntry(item)
            }
            let ids = Set(entries.map(\.id))
            let snapshot = Snapshot(items: entries, stacks: Self.filteredStacks(model.stacks, keeping: ids))
            try Self.validate(snapshot)
            if snapshot != lastSaved {
                let data = try PropertyListEncoder().encode(snapshot)
                try writePrivateSnapshot(data)
                lastSaved = snapshot
            }
            hasLegacyContent = saveInlineContent == nil && entries.contains(where: \.containsInlineContent)
            needsSave = false
            writeError = nil
        } catch {
            writeError = "Could not save the shelf. \(error.localizedDescription)"
        }
        updateMessage()
    }

    private func writePrivateSnapshot(_ data: Data) throws {
        let files = FileManager.default
        let parent = location.deletingLastPathComponent()
        try files.createDirectory(at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let staging = parent.appendingPathComponent(stagingPrefix + UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: staging) }
        let temporary = staging.appendingPathComponent("Shelf.plist")
        try data.write(to: temporary, options: .withoutOverwriting)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path)
        guard rename(temporary.path, location.path) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        try verifyPrivatePermissions()
    }

    private var stagingPrefix: String { ".\(location.lastPathComponent).write-" }

    private func removeAbandonedWrites() throws {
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

    private func verifyPrivatePermissions() throws {
        let permissions = try FileManager.default.attributesOfItem(atPath: location.path)[.posixPermissions] as? NSNumber
        guard permissions?.intValue == 0o600 else { throw CocoaError(.fileWriteNoPermission) }
    }

    func close() {
        subscription?.cancel()
        save()
        for url in scopes { url.stopAccessingSecurityScopedResource() }
        scopes.removeAll()
    }

    private func updateMessage() {
        if loadResult == .failed {
            model.persistenceMessage = "The saved shelf could not be read. Saving is paused. Use Saved Shelf Recovery in the menu bar."
        } else {
            model.persistenceMessage = writeError
        }
    }

    private func makeEntry(_ item: ShelfItem) throws -> Entry? {
        let content: Entry.Content
        var name: String?
        switch item.content {
        case .file(let url):
            let temporaryPath = PlupoTemporaryFiles.directory.resolvingSymlinksInPath().path
            guard !url.resolvingSymlinksInPath().path.hasPrefix(temporaryPath + "/") else { return nil }
            if let original = bookmarks[item.id], original.url == url {
                content = original.content
                name = original.name
            } else {
                content = try Self.makeBookmark(for: url)
                name = item.title
                bookmarks[item.id] = FileBookmark(url: url, content: content, name: name)
            }
        case .unavailableFile(let bookmark, let scoped, let title):
            content = .file(bookmark: bookmark, scoped: scoped)
            if let original = bookmarks[item.id] {
                name = original.name
            } else {
                name = title
            }
        case .text(let text): content = .text(text)
        case .link(let url, let title): content = .link(url, title: title)
        case .image(let data, let title): content = .image(data, name: title)
        }
        return Entry(id: item.id, isLocked: item.isLocked, content: content, name: name)
    }

    private static func makeBookmark(for url: URL) throws -> Entry.Content {
        if let bookmark = try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess]) {
            return .file(bookmark: bookmark, scoped: true)
        }
        return .file(bookmark: try url.bookmarkData(), scoped: false)
    }

    private static func validate(_ snapshot: Snapshot) throws {
        let itemIDs = snapshot.items.map(\.id)
        let stackIDs = snapshot.stacks.map(\.id)
        let members = snapshot.stacks.flatMap(\.members)
        guard snapshot.version == nil || snapshot.version == 1,
              Set(itemIDs).count == itemIDs.count,
              Set(stackIDs).count == stackIDs.count,
              Set(stackIDs).isDisjoint(with: itemIDs),
              Set(members).count == members.count else { throw CocoaError(.fileReadCorruptFile) }
    }

    private static func filteredStacks(_ stacks: [ShelfViewModel.Stack], keeping ids: Set<UUID>) -> [ShelfViewModel.Stack] {
        stacks.compactMap { stack in
            let members = stack.members.filter { ids.contains($0) }
            return members.count > 1 ? ShelfViewModel.Stack(id: stack.id, members: members) : nil
        }
    }

    private func restore() -> LoadResult {
        let snapshot: Snapshot
        do {
            let data = try Data(contentsOf: location)
            snapshot = try PropertyListDecoder().decode(Snapshot.self, from: data)
            try Self.validate(snapshot)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            lastSaved = Snapshot(items: [], stacks: [])
            return .missing
        } catch {
            return .failed
        }

        var reserved = Set(model.items.map(\.id) + model.stacks.map(\.id))
        do {
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: location.path)
            try verifyPrivatePermissions()
        } catch {
            writeError = "Could not restrict access to the saved shelf. \(error.localizedDescription)"
        }
        let hasInlineContent = snapshot.items.contains(where: \.containsInlineContent)
        hasLegacyContent = saveInlineContent == nil && hasInlineContent
        if saveInlineContent == false && hasInlineContent { needsSave = true }
        let entries = snapshot.items.filter {
            (saveInlineContent != false || !$0.containsInlineContent) && reserved.insert($0.id).inserted
        }
        let stacks = Self.filteredStacks(snapshot.stacks.filter { reserved.insert($0.id).inserted },
                                        keeping: Set(entries.map(\.id)))
        var partial = false
        let items = entries.map { entry in
            let content: ShelfItem.Content
            switch entry.content {
            case .file(let bookmark, let scoped):
                let resolved = resolveFile(bookmark, scoped: scoped)
                bookmarks[entry.id] = FileBookmark(url: resolved.url, content: entry.content, name: entry.name)
                if let url = resolved.url {
                    content = .file(url)
                } else {
                    partial = true
                    content = .unavailableFile(bookmark: bookmark, scoped: scoped,
                                               name: entry.name ?? resolved.name ?? "Unavailable File")
                }
            case .text(let text): content = .text(text)
            case .link(let url, let title): content = .link(url, title: title)
            case .image(let data, let name): content = .image(data, name: name)
            }
            var item = ShelfItem(id: entry.id, content: content)
            item.isLocked = entry.isLocked
            return item
        }
        lastSaved = Snapshot(items: snapshot.items,
                             stacks: Self.filteredStacks(snapshot.stacks, keeping: Set(snapshot.items.map(\.id))))
        model.restoreSavedItems(items, stacks: stacks)
        return partial ? .partial : .loaded
    }

    private func resolveFile(_ bookmark: Data, scoped: Bool) -> (url: URL?, name: String?) {
        var stale = false
        var options: URL.BookmarkResolutionOptions = [.withoutUI, .withoutMounting]
        if scoped { options.insert(.withSecurityScope) }
        guard let url = try? URL(resolvingBookmarkData: bookmark, options: options,
                                 relativeTo: nil, bookmarkDataIsStale: &stale) else { return (nil, nil) }
        let hasScope = scoped && url.startAccessingSecurityScopedResource()
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            if hasScope { url.stopAccessingSecurityScopedResource() }
            return (nil, url.lastPathComponent)
        }
        if hasScope { scopes.append(url) }
        return (url, url.lastPathComponent)
    }

    @discardableResult
    func reconnect(_ id: UUID) -> Bool {
        guard let item = model.items.first(where: { $0.id == id }),
              case .unavailableFile(let bookmark, let scoped, _) = item.content,
              let url = resolveFile(bookmark, scoped: scoped).url else { return false }
        let original = bookmarks[id]
        bookmarks[id] = FileBookmark(url: url, content: .file(bookmark: bookmark, scoped: scoped), name: original?.name)
        model.reconnectFile(id, to: url)
        return true
    }

    private func promptToReconnect(_ id: UUID) {
        guard !reconnect(id) else { return }
        let picker = NSOpenPanel()
        picker.title = "Reconnect File"
        picker.message = "Reconnect the original drive and try again, or choose the file to attach to this card."
        picker.canChooseFiles = true
        picker.canChooseDirectories = true
        picker.prompt = "Reconnect"
        guard picker.runModal() == .OK, let url = picker.url else { return }
        do {
            try reconnect(id, choosing: url)
        } catch {
            let alert = NSAlert(error: error)
            alert.messageText = "Could not reconnect the file"
            alert.runModal()
        }
    }

    func reconnect(_ id: UUID, choosing url: URL) throws {
        guard let item = model.items.first(where: { $0.id == id }),
              case .unavailableFile = item.content else { return }
        let accessing = url.startAccessingSecurityScopedResource()
        do {
            guard FileManager.default.isReadableFile(atPath: url.path) else { throw CocoaError(.fileReadNoPermission) }
            let content = try Self.makeBookmark(for: url)
            bookmarks[id] = FileBookmark(url: url, content: content, name: url.lastPathComponent)
            if accessing { scopes.append(url) }
            model.reconnectFile(id, to: url)
        } catch {
            if accessing { url.stopAccessingSecurityScopedResource() }
            throw error
        }
    }
}
