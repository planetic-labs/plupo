import AppKit
import Combine
import ImageIO
import UniformTypeIdentifiers

class ShelfViewModel: ObservableObject {
    nonisolated struct Contents: Sendable {
        let items: [ShelfItem]
        let stacks: [Stack]
        fileprivate let stacksByID: [UUID: Stack]
        fileprivate let itemIDs: Set<UUID>

        fileprivate init(items: [ShelfItem], reusing previous: Contents? = nil) {
            self.items = items
            if let previous,
               items.elementsEqual(previous.items, by: { $0.id == $1.id && $0.groupID == $1.groupID }) {
                stacks = previous.stacks
                stacksByID = previous.stacksByID
                itemIDs = previous.itemIDs
            } else {
                itemIDs = Set(items.map(\.id))
                stacks = Stack.visible(in: items)
                stacksByID = Dictionary(uniqueKeysWithValues: stacks.map { ($0.id, $0) })
            }
        }
    }

    private struct ObservedFile {
        let url: URL
        let identity: ShelfItem.FileIdentity
        let bookmark: Data
    }

    private var fileLocations: [UUID: ObservedFile] = [:]

    func refreshTrashLocations() {
        guard fileTransferStatus == nil else { return }
        var moved: [UUID: URL] = [:]
        for (id, file) in fileLocations {
            guard ShelfItem.FileIdentity(file.url) != file.identity,
                  let target = try? FileBookmarkAccess.unscoped.resolve(file.bookmark).url,
                  (ShelfItem.isInTrash(file.url) || ShelfItem.isInTrash(target)),
                  let current = ShelfItem.FileIdentity(target),
                  file.identity.identifiesSameObject(as: current) else { continue }
            moved[id] = target
        }
        if !moved.isEmpty { finishFileMove(destinations: moved, keepItems: true) }
    }

    private func updateFileLocations(_ items: [ShelfItem]) {
        var locations: [UUID: ObservedFile] = [:]
        for item in items {
            guard case .file(let url) = item.content, let identity = item.fileIdentity else { continue }
            if let previous = fileLocations[item.id], previous.url == url, previous.identity == identity {
                locations[item.id] = previous
            } else if let bookmark = try? FileBookmarkAccess.unscoped.bookmark(for: url) {
                locations[item.id] = ObservedFile(url: url, identity: identity, bookmark: bookmark)
            }
        }
        fileLocations = locations
    }

    @Published private(set) var contents = Contents(items: [])

    private(set) var items: [ShelfItem] {
        get { contents.items }
        set {
            let previous = contents
            let updated = Contents(items: newValue, reusing: previous)
            if !fileHistory.isEmpty {
                let current = Dictionary(uniqueKeysWithValues: newValue.map { ($0.id, $0) })
                fileHistory = fileHistory.compactMap { old in
                    let card = current[old.id] ?? old
                    return card.isHistoryFile ? card : nil
                }
            }
            contents = updated
            temporaryFilesDirty = true
            updateFileLocations(newValue)
            displayCache.removeAll()
            let survivingSelection = selectedIDs.intersection(updated.itemIDs)
            if survivingSelection != selectedIDs { selectedIDs = survivingSelection }
            let survivingExpansion = expandedStacks.intersection(updated.stacksByID.keys)
            if survivingExpansion != expandedStacks { expandedStacks = survivingExpansion }
        }
    }

    nonisolated struct Stack: Identifiable, Codable, Equatable, Sendable {
        let id: UUID
        let members: [UUID]

        // Membership lives on the card. A lone member retains its identity but has no header.
        static func visible(in items: [ShelfItem]) -> [Stack] {
            var order: [UUID] = []
            var groups: [UUID: [UUID]] = [:]
            for item in items {
                guard let id = item.groupID else { continue }
                if groups[id] == nil { order.append(id) }
                groups[id, default: []].append(item.id)
            }
            return order.compactMap { id in
                guard let members = groups[id], members.count > 1 else { return nil }
                return Stack(id: id, members: members)
            }
        }
    }

    var stacks: [Stack] { contents.stacks }
    private var stacksByID: [UUID: Stack] { contents.stacksByID }

    func stack(for item: ShelfItem) -> Stack? {
        item.groupID.flatMap { stacksByID[$0] }
    }

    @Published private(set) var expandedStacks = Set<UUID>()
    @Published var isCollapsed = false
    @Published var showsShelfDetails = false

    func toggleStack(_ id: UUID) {
        guard stacksByID[id] != nil else { return }
        lastRemoved?.expandedStacks.remove(id)
        if expandedStacks.remove(id) == nil { expandedStacks.insert(id) }
    }

    func splitStack(_ id: UUID) {
        // Undo restores cards, but must not undo an explicit split.
        lastRemoved?.detach(from: id)
        for i in fileHistory.indices where fileHistory[i].groupID == id { fileHistory[i].groupID = nil }
        trimHistory()
        guard items.contains(where: { $0.groupID == id }) else { return }
        items = items.map { item in
            var updated = item
            if updated.groupID == id { updated.groupID = nil }
            return updated
        }
    }

    func stackItems(_ stack: Stack) -> [ShelfItem] {
        let members = Set(stack.members)
        return items.filter { members.contains($0.id) }
    }

    private struct DisplayGroup {
        let stack: Stack?
        let items: [ShelfItem]
    }

    struct DisplayRow: Identifiable {
        let item: ShelfItem
        var header: Stack? = nil
        var indented = false
        var id: UUID { header?.id ?? item.id }
    }

    private var displayCache: [ShelfSortOrder: [DisplayGroup]] = [:]

    func displayItems(sortedBy order: ShelfSortOrder) -> [ShelfItem] {
        sortedGroups(by: order).flatMap(\.items)
    }

    func displayRows(sortedBy order: ShelfSortOrder) -> [DisplayRow] {
        sortedGroups(by: order).flatMap { group -> [DisplayRow] in
            guard let stack = group.stack else { return [DisplayRow(item: group.items[0])] }
            let header = DisplayRow(item: group.items[0], header: stack)
            guard expandedStacks.contains(stack.id) else { return [header] }
            return [header] + group.items.map { DisplayRow(item: $0, indented: true) }
        }
    }

    func displayRowID(for item: ShelfItem) -> UUID {
        guard let stack = stack(for: item), !expandedStacks.contains(stack.id) else { return item.id }
        return stack.id
    }

    private func sortedGroups(by order: ShelfSortOrder) -> [DisplayGroup] {
        if let cached = displayCache[order] { return cached }
        let itemsByID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        let groups = items.compactMap { item -> DisplayGroup? in
            guard let stack = stack(for: item) else { return DisplayGroup(stack: nil, items: [item]) }
            guard stack.members.first == item.id else { return nil }
            return DisplayGroup(stack: stack, items: stack.members.compactMap { itemsByID[$0] })
        }
        let sorted: [DisplayGroup]
        switch order {
        case .oldestFirst: sorted = groups
        case .newestFirst: sorted = Array(groups.reversed())
        case .largestFirst, .smallestFirst:
            let sized = groups.map { group in
                let sizes = group.items.compactMap(\.byteCount)
                return (group: group, size: sizes.count == group.items.count ? sizes.reduce(0, +) : nil)
            }
            sorted = sized.sorted { first, second in
                guard let a = first.size else { return false }
                guard let b = second.size else { return true }
                return order == .largestFirst ? a > b : a < b
            }.map(\.group)
        case .name, .type:
            sorted = groups.sorted {
                let first = $0.items[0]
                let second = $1.items[0]
                if order == .type {
                    let comparison = first.sortType.localizedStandardCompare(second.sortType)
                    if comparison != .orderedSame { return comparison == .orderedAscending }
                }
                return first.title.localizedStandardCompare(second.title) == .orderedAscending
            }
        }
        displayCache[order] = sorted
        return sorted
    }

    private struct RemovedBatch {
        var entries: [(index: Int, item: ShelfItem)]
        var expandedStacks: Set<UUID>

        mutating func detach(from id: UUID) {
            for index in entries.indices where entries[index].item.groupID == id {
                entries[index].item.groupID = nil
            }
            expandedStacks.remove(id)
        }
    }

    // Session only. History is ordered by addition, independent of display sorting.
    private(set) var fileHistory: [ShelfItem] = []
    var onHistoryCleared: (() -> Void)?

    private func recordHistory(_ incoming: [ShelfItem]) {
        let files = incoming.filter(\.isHistoryFile)
        guard !files.isEmpty else { return }
        let ids = Set(files.map(\.id))
        fileHistory.removeAll { ids.contains($0.id) }
        fileHistory.append(contentsOf: files)
        trimHistory()
    }

    private func trimHistory() {
        // Evict entire groups, never just some members of a stack.
        var costs: [UUID: Int] = [:]
        for card in fileHistory {
            if case .image(let data, _) = card.content { costs[card.groupID ?? card.id, default: 0] += data.count }
        }
        var keep = Set<UUID>()
        var bytes = 64 * 1024 * 1024
        for card in fileHistory.reversed() {
            let key = card.groupID ?? card.id
            if keep.contains(key) { continue }
            let cost = costs[key] ?? 0
            guard keep.count < 50, cost <= bytes else { continue }
            bytes -= cost
            keep.insert(key)
        }
        fileHistory.removeAll { !keep.contains($0.groupID ?? $0.id) }
        temporaryFilesDirty = true
    }

    func clearFileHistory() {
        fileHistory.removeAll()
        temporaryFilesDirty = true
        onHistoryCleared?()
    }

    func restoreHistory(_ ids: Set<UUID>) {
        let cards = fileHistory.filter { ids.contains($0.id) }
        guard let first = cards.first else { return }
        let missing = cards.filter { !contents.itemIDs.contains($0.id) }
        if !missing.isEmpty {
            let restored = missing.map { card -> ShelfItem in
                guard case .file(let url) = card.content, !card.matchesFile(at: url) else { return card }
                // A different file at the old path must never become an action target.
                return card.replacingContent(with: .unavailableFile(bookmark: nil, scoped: false, name: card.title))
            }
            if var batch = lastRemoved {
                batch.entries.removeAll { ids.contains($0.item.id) }
                lastRemoved = batch.entries.isEmpty ? nil : batch
            }
            items.append(contentsOf: restored)
            onItemsChanged?()
        }
        isCollapsed = false
        if let stack = stack(for: first) {
            expandedStacks.remove(stack.id)
            keyboardRowID = stack.id
        } else {
            keyboardRowID = first.id
        }
        selectedIDs = Set(cards.map(\.id))
    }

    private var lastRemoved: RemovedBatch? {
        didSet { temporaryFilesDirty = true }
    }
    private var temporaryFilesDirty = false
    private var checkingFiles = false
    private var deadlines: [ShelfItem.FileIdentity: Date] = [:]
    private var nextCleanup: Date?
    typealias TemporaryFile = PlupoTemporaryFiles.TemporaryFile

    enum FileUse { case busy, shelf, undo, history, waiting, inactive, unused }

    private func references(_ card: ShelfItem, _ file: TemporaryFile) -> Bool {
        guard case .file(let url) = card.content else { return false }
        return card.fileIdentity?.path == file.path || url.path == file.path
    }

    private func holds(_ card: ShelfItem, _ file: TemporaryFile) -> Bool {
        references(card, file) || (file.kind == .export && file.owner == card.id)
    }

    func fileUse(_ file: TemporaryFile) -> FileUse {
        if ScopedFileAccess.uses(file.path) || operations.retainedInputs.contains(where: { holds($0, file) }) {
            return .busy
        }
        if items.contains(where: { holds($0, file) }) { return .shelf }
        if lastRemoved?.entries.contains(where: { holds($0.item, file) }) == true { return .undo }
        if fileHistory.contains(where: { references($0, file) }) { return .history }
        if !file.current { return .inactive }
        if operations.running || isLoadingDrop { return .busy } // Unpublished output or provider copy.
        return PlupoTemporaryFiles.wasShared(file.path) ? .waiting : .unused
    }

    func deleteTemporaryFile(_ file: TemporaryFile) throws {
        guard fileUse(file) != .busy else { throw POSIXError(.EBUSY) }
        try PlupoTemporaryFiles.erase(file)
        deadlines[file.id] = nil
        fileHistory.removeAll { references($0, file) }
        // Discard only affected references after unlink succeeds. Never push a new Undo batch.
        if var batch = lastRemoved, batch.entries.contains(where: { references($0.item, file) }) {
            batch.entries.removeAll { references($0.item, file) }
            lastRemoved = batch.entries.isEmpty ? nil : batch
        }
        if items.contains(where: { references($0, file) }) {
            items.removeAll { references($0, file) }
        }
        onItemsChanged?()
    }

    func checkTemporaryFiles(now: Date = Date()) {
        guard !checkingFiles, !isLoadingDrop, !operations.running,
              temporaryFilesDirty || (nextCleanup.map { $0 <= now } ?? false) else { return }
        temporaryFilesDirty = false
        checkingFiles = true
        Task {
            let files = await Task.detached(priority: .utility) {
                PlupoTemporaryFiles.inventory(includeInactive: false)
            }.value
            checkingFiles = false
            collectTemporaryFiles(files, now: Date())
        }
    }

    func collectTemporaryFiles(_ files: [TemporaryFile], now: Date) {
        nextCleanup = nil
        var waiting: [ShelfItem.FileIdentity: Date] = [:]
        for file in files where file.current {
            switch fileUse(file) {
            case .shelf, .undo, .history, .inactive: continue
            case .busy:
                nextCleanup = now.addingTimeInterval(5)
                continue
            case .waiting:
                let deadline = deadlines[file.id] ?? now.addingTimeInterval(300)
                if deadline > now {
                    waiting[file.id] = deadline
                    nextCleanup = min(nextCleanup ?? deadline, deadline)
                    continue
                }
            case .unused: break
            }
            do { try PlupoTemporaryFiles.erase(file) }
            catch { nextCleanup = now.addingTimeInterval(30) }
        }
        deadlines = waiting
    }

    var canRestoreLastRemoved: Bool { lastRemoved != nil }
    var cardsNeedingAccess: [ShelfItem] {
        let active = items + (lastRemoved?.entries.map(\.item) ?? [])
        let ids = Set(active.map(\.id))
        return active + fileHistory.filter { !ids.contains($0.id) }
    }
    var fileIDsNeedingAccess: Set<UUID> {
        Set(cardsNeedingAccess.compactMap { item in
            if case .file = item.content { return item.id }
            return nil
        })
    }

    private func rememberRemoval(_ entries: [(index: Int, item: ShelfItem)]) {
        guard !entries.isEmpty else { return }
        let affected = entries.compactMap { $0.item.groupID }
        lastRemoved = RemovedBatch(entries: entries, expandedStacks: expandedStacks.intersection(affected))
    }

    @discardableResult
    func restoreLastRemoved() -> Bool {
        guard let batch = lastRemoved else { return false }
        lastRemoved = nil
        var restored: [ShelfItem] = []
        restored.reserveCapacity(items.count + batch.entries.count)
        var reserved = reservedIDs
        var next = items.startIndex
        // Removal records are collected in shelf order.
        for entry in batch.entries where reserved.insert(entry.item.id).inserted {
            let count = min(max(0, entry.index - restored.count), items.endIndex - next)
            restored.append(contentsOf: items[next..<(next + count)])
            next += count
            restored.append(entry.item)
        }
        restored.append(contentsOf: items[next...])
        items = restored
        let expansion = expandedStacks.union(batch.expandedStacks.intersection(stacksByID.keys))
        if expansion != expandedStacks { expandedStacks = expansion }
        onItemsChanged?()
        return true
    }

    private func removeItems(where shouldRemove: (ShelfItem) -> Bool) {
        let removed = items.enumerated().filter { shouldRemove($0.element) }
        guard !removed.isEmpty else { return }
        rememberRemoval(removed.map { (index: $0.offset, item: $0.element) })
        items.removeAll(where: shouldRemove)
        onItemsChanged?()
    }

    @Published private(set) var keyboardRowID: UUID?

    func focusKeyboardRow(_ row: DisplayRow) {
        keyboardRowID = row.id
        if let header = row.header {
            let ids = Set(header.members)
            if selectedIDs != ids { selectedIDs = ids }
        } else {
            select(row.item.id, extending: false)
        }
    }

    @Published private(set) var selectedIDs = Set<UUID>()
    @Published private(set) var dropError: String?
    @Published var fileTransferStatus: String?
    var fileTransferCancelled = false
    let operations = ShelfOperations()
    private var importTail: Task<Void, Never>?
    private var pendingDrops = 0
    private let importTimeout: TimeInterval

    init(importTimeout: TimeInterval = 2.5) {
        self.importTimeout = importTimeout
        operations.deliver = { [weak self] in self?.addItems($0) }
        operations.changed = { [weak self] in
            self?.temporaryFilesDirty = true
            self?.onItemsChanged?()
        }
    }
    @Published var persistenceMessage: String? {
        didSet { if oldValue != persistenceMessage { onItemsChanged?() } }
    }

    var onItemsChanged: (() -> Void)?
    var onDropStarted: (() -> Void)?
    var onDropFinished: (() -> Void)?
    var onReconnectFile: ((UUID) -> Void)?

    var isLoadingDrop: Bool { pendingDrops > 0 }

    // Card and group IDs share the same namespace in the scroll view.
    var reservedIDs: Set<UUID> {
        var reserved = Set(items.map(\.id)).union(items.compactMap(\.groupID))
        if let lastRemoved {
            reserved.formUnion(lastRemoved.entries.compactMap { $0.item.groupID })
        }
        return reserved
    }

    func restoreSavedItems(_ saved: [ShelfItem]) {
        var reserved = reservedIDs
        var incoming = saved.filter { reserved.insert($0.id).inserted }
        // A recovered snapshot can be merged into a nonempty session.
        let cardIDs = Set(items.map(\.id) + incoming.map(\.id))
        for i in incoming.indices {
            if let id = incoming[i].groupID, cardIDs.contains(id) {
                incoming[i].groupID = nil
            }
        }
        recordHistory(incoming)
        items.insert(contentsOf: incoming, at: 0)
        onItemsChanged?()
    }

    private enum Grouping {
        case separate, stack, filesOnly, existing(UUID)
    }

    private func append(_ newItems: [ShelfItem], grouping: Grouping) {
        let groupID: UUID?
        switch grouping {
        case .separate: groupID = nil
        case .stack: groupID = newItems.count > 1 ? UUID() : nil
        case .filesOnly:
            groupID = newItems.count > 1 && newItems.allSatisfy {
                if case .file = $0.content { return true }
                return false
            } ? UUID() : nil
        case .existing(let id): groupID = id
        }
        var reserved = reservedIDs
        if let groupID { reserved.insert(groupID) }
        let incoming = newItems.compactMap { item -> ShelfItem? in
            guard reserved.insert(item.id).inserted else { return nil }
            var updated = item
            updated.addedAt = Date()
            updated.groupID = groupID
            return updated
        }
        recordHistory(incoming)
        items.append(contentsOf: incoming)
    }

    func addItems(_ newItems: [ShelfItem], asStack: Bool = false) {
        append(newItems, grouping: asStack ? .stack : .separate)
        onItemsChanged?()
    }

    func reconnectFile(_ id: UUID, to url: URL) {
        guard let index = items.firstIndex(where: { $0.id == id }),
              case .unavailableFile = items[index].content else { return }
        items[index] = items[index].relocated(to: url)
        onItemsChanged?()
    }

    func useSavedCopy(_ id: UUID, at url: URL) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index] = items[index].relocated(to: url)
        onItemsChanged?()
    }

    @discardableResult
    func addItemsToFolderStack(_ newItems: [ShelfItem], continuing previousID: UUID?) -> UUID {
        let id: UUID
        if let previousID, items.contains(where: { $0.groupID == previousID })
            || lastRemoved?.entries.contains(where: { $0.item.groupID == previousID }) == true {
            id = previousID
        } else {
            id = UUID()
        }
        append(newItems, grouping: .existing(id))
        onItemsChanged?()
        return id
    }

    // Old monitors saved a list of card IDs. Never regroup explicitly separated cards.
    func migrateFolderGroup(members: Set<UUID>) -> UUID? {
        let remaining = items.filter { members.contains($0.id) }
        guard let first = remaining.first else { return nil }
        if let id = first.groupID, remaining.allSatisfy({ $0.groupID == id }) {
            return id
        }
        guard remaining.count == 1, let index = items.firstIndex(where: { $0.id == first.id }) else { return nil }
        let id = UUID()
        items[index].groupID = id
        return id
    }

    func renameFile(_ id: UUID, to name: String) throws -> URL? {
        guard let index = items.firstIndex(where: { $0.id == id }),
              case .file(let source) = items[index].content else { return nil }
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        guard source.lastPathComponent != name else { return nil }
        let destination = source.deletingLastPathComponent().appendingPathComponent(name)
        let accessing = source.startAccessingSecurityScopedResource()
        defer { if accessing { source.stopAccessingSecurityScopedResource() } }
        let original = items[index]
        guard let identity = original.fileIdentity, original.matchesFile(at: source) else { throw CocoaError(.fileReadNoSuchFile) }
        try FileManager.default.moveItem(at: source, to: destination)
        let moved = original.relocated(to: destination)
        items = items.map { $0.fileIdentity == identity ? $0.replacingContent(with: moved.content) : $0 }
        updateRemovedFileReferences([identity: moved.content])
        onItemsChanged?()
        return destination
    }

    func toggleLock(for item: ShelfItem, allItems: Bool = false) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        let shouldLock = !items[index].isLocked
        let ids = allItems ? Set(items.map(\.id)) : [item.id]
        setLocked(shouldLock, for: ids)
    }

    func removeItem(_ item: ShelfItem) {
        removeItems { $0.id == item.id }
    }

    func reportDropError(_ message: String) {
        dropError = message
        onItemsChanged?()
    }

    func dismissDropError() {
        dropError = nil
        onItemsChanged?()
    }

    func clearAll() {
        removeItems { !$0.isLocked }
    }

    func select(_ id: UUID, extending: Bool) {
        if extending {
            var next = selectedIDs
            if !next.insert(id).inserted { next.remove(id) }
            selectedIDs = next
        } else if selectedIDs != [id] {
            selectedIDs = [id]
        }
    }

    func selectAll() {
        let next = Set(items.map(\.id))
        if next != selectedIDs { selectedIDs = next }
    }

    func setSelectionLocked(_ locked: Bool) {
        setLocked(locked, for: selectedIDs)
    }

    private func setLocked(_ locked: Bool, for ids: Set<UUID>) {
        guard items.contains(where: { ids.contains($0.id) && $0.isLocked != locked }) else { return }
        items = items.map { item in
            guard ids.contains(item.id) else { return item }
            var updated = item
            updated.isLocked = locked
            return updated
        }
    }

    func removeSelection() {
        let selection = selectedIDs
        removeItems { selection.contains($0.id) }
    }

    func reportIncompleteExport(_ missing: [ShelfItem], total: Int) {
        let inaccessible = missing.filter {
            switch $0.content {
            case .unavailableFile, .file: return true
            default: return false
            }
        }.count
        let unsupported = missing.filter {
            if case .image = $0.content { return $0.exportSource == nil }
            return false
        }.count
        let exportFailures = missing.count - inaccessible - unsupported
        var details: [String] = []
        if inaccessible > 0 { details.append(String(localized: "export.inaccessibleCount", defaultValue: "Inaccessible: \(inaccessible)")) }
        if unsupported > 0 { details.append(String(localized: "export.unsupportedCount", defaultValue: "Unsupported: \(unsupported)")) }
        if exportFailures > 0 { details.append(String(localized: "export.failedCount", defaultValue: "Export failed: \(exportFailures)")) }
        let reasons = details.formatted(.list(type: .and))
        reportDropError(total == 1
            ? String(localized: "export.item.failure", defaultValue: "Could not prepare this item (\(reasons)).")
            : String(localized: "export.items.partialFailure", defaultValue: "Could not prepare \(missing.count) of \(total) items (\(reasons)). Select the available items and try again."))
    }

    @discardableResult
    func copySelection(to pasteboard: NSPasteboard) -> Bool {
        let selection = items.filter { selectedIDs.contains($0.id) }
        var missing: [ShelfItem] = []
        let writers: [NSPasteboardWriting] = selection.compactMap { item in
            var writer: NSPasteboardWriting?
            defer { if writer == nil { missing.append(item) } }
            switch item.content {
            case .text(let text): writer = text as NSString
            case .image(let data, _):
                let entry = NSPasteboardItem()
                guard let source = ShelfItem.importableImageSource(data), let type = CGImageSourceGetType(source),
                      entry.setData(data, forType: NSPasteboard.PasteboardType(type as String)) else {
                    writer = nil
                    return nil
                }
                writer = entry
            default: writer = item.pasteboardWriter()
            }
            return writer
        }
        guard missing.isEmpty else { reportIncompleteExport(missing, total: selection.count); return false }
        guard !writers.isEmpty else { return false }
        pasteboard.clearContents()
        return pasteboard.writeObjects(writers)
    }

    func itemsForDrag(startingAt id: UUID) -> [ShelfItem] {
        items.filter { selectedIDs.contains(id) ? selectedIDs.contains($0.id) : $0.id == id }
    }

    func finishDrag(itemIDs: Set<UUID>, operation: NSDragOperation, keepItems: Bool) {
        guard !operation.isEmpty, !keepItems else { return }
        removeItems { itemIDs.contains($0.id) && !$0.isLocked }
    }

    struct MoveReference {
        let reference: NSURL
        let bookmark: Data?
        let scoped: Bool

        init?(url: URL) {
            guard FileManager.default.fileExists(atPath: url.path),
                  let reference = (url as NSURL).fileReferenceURL() else { return nil }
            self.reference = reference as NSURL
            let scopedBookmark = try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess])
            bookmark = scopedBookmark ?? (try? url.bookmarkData())
            scoped = scopedBookmark != nil
        }
    }

    func finishDraggedFileMove(itemIDs: Set<UUID>, references: [UUID: MoveReference], keepItems: Bool) {
        var destinations: [UUID: URL] = [:]
        for id in itemIDs {
            if let url = references[id]?.reference.filePathURL, FileManager.default.fileExists(atPath: url.path) {
                destinations[id] = url
            }
        }
        finishFileMove(itemIDs: itemIDs, destinations: destinations, references: references, keepItems: keepItems)
    }

    func finishFileMove(destinations: [UUID: URL], keepItems: Bool) {
        finishFileMove(itemIDs: Set(destinations.keys), destinations: destinations, references: [:], keepItems: keepItems)
    }

    private func finishFileMove(itemIDs: Set<UUID>, destinations: [UUID: URL],
                                references: [UUID: MoveReference], keepItems: Bool) {
        var removed: [(index: Int, item: ShelfItem)] = []
        var unresolved = false
        var updates: [ShelfItem.FileIdentity: ShelfItem.Content] = [:]
        var selectedUpdates: [UUID: ShelfItem.Content] = [:]
        for item in items where itemIDs.contains(item.id) {
            let content: ShelfItem.Content
            if let url = destinations[item.id] {
                content = .file(url)
            } else {
                unresolved = true
                let reference = references[item.id]
                content = .unavailableFile(bookmark: reference?.bookmark, scoped: reference?.scoped ?? false, name: item.title)
            }
            selectedUpdates[item.id] = content
            if let identity = item.fileIdentity {
                if case .file = updates[identity] { continue }
                updates[identity] = content
            }
        }
        updateRemovedFileReferences(updates)
        let remaining = items.enumerated().compactMap { index, item -> ShelfItem? in
            guard let content = item.fileIdentity.flatMap({ updates[$0] }) ?? selectedUpdates[item.id] else { return item }
            let updated = item.replacingContent(with: content)
            guard itemIDs.contains(item.id), !keepItems, !item.isLocked, case .file = content else { return updated }
            removed.append((index, updated))
            return nil
        }
        rememberRemoval(removed)
        items = remaining
        if unresolved {
            dropError = String(localized: "files.move.unresolved", defaultValue: "Plupo could not locate some moved files. Use Reconnect File… to find them.")
        }
        onItemsChanged?()
    }

    private func updateRemovedFileReferences(_ updates: [ShelfItem.FileIdentity: ShelfItem.Content]) {
        fileHistory = fileHistory.compactMap { card in
            guard let identity = card.fileIdentity, let content = updates[identity] else { return card }
            let updated = card.replacingContent(with: content)
            return updated.isHistoryFile ? updated : nil
        }
        guard let batch = lastRemoved else { return }
        lastRemoved = RemovedBatch(entries: batch.entries.map { entry in
            guard let identity = entry.item.fileIdentity, let content = updates[identity] else { return entry }
            return (entry.index, entry.item.replacingContent(with: content))
        }, expandedStacks: batch.expandedStacks)
    }

    @discardableResult
    func importClipboard(_ pasteboard: NSPasteboard) -> Bool {
        var remaining = PlupoTemporaryFiles.maximumBatchBytes
        let imported = (pasteboard.pasteboardItems ?? []).prefix(PlupoTemporaryFiles.maximumImportItems).compactMap { entry -> ShelfItem? in
            guard let (type, data) = ShelfImportPolicy.read(entry, remaining: remaining),
                  let content = Self.decode(data as NSData, type: type.rawValue, name: nil) else { return nil }
            remaining -= data.count
            return ShelfItem(content: content)
        }
        guard !imported.isEmpty else { return false }
        addItems(imported)
        return true
    }

    @MainActor private final class ProviderBatch {
        let candidates: [(provider: NSItemProvider, types: [UTType])]

        init(_ candidates: [(provider: NSItemProvider, types: [UTType])]) {
            self.candidates = candidates
        }
    }

    private func load(_ batch: ProviderBatch, at index: Int, deadline: TimeInterval) async -> Imported? {
        let candidate = batch.candidates[index]
        return await load(candidate.provider, types: candidate.types, deadline: deadline)
    }

    private func batch(for providers: [NSItemProvider]) -> ProviderBatch {
        let candidates = providers.prefix(PlupoTemporaryFiles.maximumImportItems)
            .compactMap { provider -> (provider: NSItemProvider, types: [UTType])? in
                let types = ShelfImportPolicy.providerTypes(provider)
                return types.isEmpty ? nil : (provider, types)
            }
        return ProviderBatch(candidates)
    }

    private func readBatch(_ batch: ProviderBatch) async -> [ShelfItem] {
        let candidateCount = batch.candidates.count
        let deadline = ProcessInfo.processInfo.systemUptime + 12
        var results: [Int: ShelfItem.Content] = [:]
        var remainingBytes = PlupoTemporaryFiles.maximumBatchBytes
        await withTaskGroup(of: (Int, Imported?).self) { group in
            var next = 0
            func enqueue() {
                guard !Task.isCancelled, next < candidateCount else { return }
                let index = next
                next += 1
                group.addTask { (index, await self.load(batch, at: index, deadline: deadline)) }
            }
            for _ in 0..<min(3, candidateCount) { enqueue() }
            for await (index, result) in group {
                if let result {
                    if result.cost <= remainingBytes {
                        results[index] = result.content
                        remainingBytes -= result.cost
                    } else {
                        result.discardTemporaryFile()
                    }
                }
                enqueue()
            }
        }
        return results.keys.sorted().compactMap { results[$0].map { ShelfItem(content: $0) } }
    }

    func actionInput(_ providers: [NSItemProvider]) -> (@MainActor () async throws -> [ShelfItem])? {
        let batch = batch(for: providers)
        let count = providers.count
        guard count > 0, batch.candidates.count == count else { return nil }
        var cached: [ShelfItem]?
        return { [weak self] in
            if let cached { return cached }
            guard let self else { throw CancellationError() }
            let items = await self.readBatch(batch)
            try Task.checkCancellation()
            guard items.count == count else { throw CocoaError(.fileReadUnknown) }
            cached = items
            return items
        }
    }

    @discardableResult
    func handleDroppedProviders(_ providers: [NSItemProvider], originalCount: Int? = nil) -> Bool {
        let batch = batch(for: providers)
        let offered = originalCount ?? providers.count
        guard !batch.candidates.isEmpty else {
            if offered > 0 { reportDropError(String(localized: "import.items.unsupported", defaultValue: "Could not import \(offered) items. No supported data was available.")) }
            return false
        }
        dropError = nil
        pendingDrops += 1
        onDropStarted?()
        let previous = importTail
        importTail = Task {
            await previous?.value
            let imported = await readBatch(batch)
            self.append(imported, grouping: .filesOnly)
            pendingDrops -= 1
            if pendingDrops == 0 { importTail = nil }
            if imported.count < offered {
                dropError = String(localized: "import.items.partialFailure", defaultValue: "Items that could not be imported: \(offered - imported.count) of \(offered). Check the format, size, and loading time.")
            }
            onDropFinished?()
            onItemsChanged?()
        }
        return true
    }

    private nonisolated struct Imported: Sendable {
        let content: ShelfItem.Content
        let cost: Int
        var temporaryFile: URL? = nil

        func discardTemporaryFile() {
            if let temporaryFile {
                try? FileManager.default.removeItem(at: temporaryFile.deletingLastPathComponent())
            }
        }
    }

    private func load(_ provider: NSItemProvider, types: [UTType], deadline: TimeInterval) async -> Imported? {
        let name = provider.suggestedName
        for type in types.prefix(4) {
            let identifier = type.identifier
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { return nil }
            if let item = await loadRepresentation(timeout: min(importTimeout, remaining), start: { gate, finish in
                if type.conforms(to: .url) || identifier == NSPasteboard.PasteboardType.color.rawValue {
                    return provider.loadDataRepresentation(forTypeIdentifier: identifier) { data, error in
                        guard !gate.isCancelled else { return }
                        DispatchQueue.main.async {
                            guard !gate.isCancelled else { return }
                            guard error == nil, let data, data.count <= 16_384,
                                  let content = Self.decode(data as NSData, type: identifier, name: name) else {
                                finish(nil)
                                return
                            }
                            finish(Imported(content: content, cost: data.count))
                        }
                    }
                }
                if ShelfImportPolicy.isMailMessage(type) {
                    return provider.loadFileRepresentation(forTypeIdentifier: identifier) { url, error in
                        var result: Imported?
                        if !gate.isCancelled, error == nil, let url,
                           let data = PlupoTemporaryFiles.readImportData(url) {
                            let ext = ["eml", "emlx"].contains(url.pathExtension.lowercased()) ? url.pathExtension : "eml"
                            let proposed = (name ?? url.lastPathComponent) as NSString
                            let base = proposed.pathExtension.isEmpty ? proposed.lastPathComponent : (proposed.lastPathComponent as NSString).deletingPathExtension
                            if let file = PlupoTemporaryFiles.writeExport(data, itemID: UUID(), fileName: "\(base).\(ext)", kind: .imported) {
                                result = Imported(content: .file(file), cost: data.count, temporaryFile: file)
                            }
                        }
                        let imported = result
                        DispatchQueue.main.async {
                            if gate.isCancelled { imported?.discardTemporaryFile() }
                            else { finish(imported) }
                        }
                    }
                }
                if type.conforms(to: .image) || type.conforms(to: .text) {
                    return provider.loadInPlaceFileRepresentation(forTypeIdentifier: identifier) { url, inPlace, error in
                        guard !gate.isCancelled else { return }
                        // A named original can be advertised solely as text or image content.
                        let original = error == nil && inPlace && url.map(ShelfItem.isLocalFileURL) == true ? url : nil
                        let limit = type.conforms(to: .image) ? PlupoTemporaryFiles.maximumImportBytes : 256 * 1024
                        let data = error == nil && original == nil
                            ? url.flatMap { PlupoTemporaryFiles.readImportData($0, limit: limit) }
                            : nil
                        DispatchQueue.main.async {
                            guard !gate.isCancelled else { return }
                            if let original {
                                finish(Imported(content: .file(original), cost: 0))
                            } else if let data, let content = Self.decode(data as NSData, type: identifier, name: name) {
                                finish(Imported(content: content, cost: data.count))
                            } else {
                                finish(nil)
                            }
                        }
                    }
                }
                return provider.loadInPlaceFileRepresentation(forTypeIdentifier: identifier) { url, inPlace, error in
                    guard !gate.isCancelled else { return }
                    let result: Imported?
                    if error != nil || url.map(ShelfItem.isLocalFileURL) != true {
                        result = nil
                    } else if let url, inPlace {
                        result = Imported(content: .file(url), cost: 0)
                    } else if let url, let data = PlupoTemporaryFiles.readImportData(url),
                              let retained = PlupoTemporaryFiles.writeExport(data, itemID: UUID(), fileName: url.lastPathComponent, kind: .imported) {
                        result = Imported(content: .file(retained), cost: data.count, temporaryFile: retained)
                    } else {
                        result = nil
                    }
                    DispatchQueue.main.async {
                        if gate.isCancelled { result?.discardTemporaryFile() }
                        else { finish(result) }
                    }
                }
            }) { return item }
        }
        return nil
    }

    private func loadRepresentation(
        timeout: TimeInterval,
        start: (Progress, @escaping @MainActor @Sendable (Imported?) -> Void) -> Progress
    ) async -> Imported? {
        await withCheckedContinuation { continuation in
            let gate = Progress(totalUnitCount: 1)
            var completed = false
            let request = start(gate) { result in
                guard !completed else {
                    result?.discardTemporaryFile()
                    return
                }
                completed = true
                gate.cancel()
                continuation.resume(returning: result)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) {
                guard !completed else { return }
                completed = true
                gate.cancel()
                request.cancel()
                continuation.resume(returning: nil)
            }
        }
    }

    static func decode(_ value: NSSecureCoding?, type identifier: String, name: String?) -> ShelfItem.Content? {
        if identifier == NSPasteboard.PasteboardType.color.rawValue,
           let data = value as? Data,
           let decoded = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSColor.self, from: data),
           let color = decoded.usingColorSpace(.sRGB) {
            let values = [color.redComponent, color.greenComponent, color.blueComponent]
            guard values.allSatisfy(\.isFinite) else { return nil }
            let bytes = values.map { Int((min(1, max(0, $0)) * 255).rounded()) }
            return .text(String(format: "#%02X%02X%02X", bytes[0], bytes[1], bytes[2]))
        }
        guard let type = UTType(identifier) else { return nil }
        if type.conforms(to: .fileURL) || type.conforms(to: .url) {
            let url: URL?
            if let value = value as? URL { url = value }
            else if let data = value as? Data { url = URL(dataRepresentation: data, relativeTo: nil) }
            else if let string = value as? String { url = URL(string: string) }
            else { url = nil }
            guard let url, url.scheme != nil else { return nil }
            if url.isFileURL || type.conforms(to: .fileURL) {
                return ShelfItem.isLocalFileURL(url) ? .file(url) : nil
            }
            return .link(url, title: name)
        }
        if type.conforms(to: .image) {
            guard let data = value as? Data, ShelfItem.importableImageSource(data) != nil else { return nil }
            return .image(data, name: name ?? "Image")
        }
        if type.conforms(to: .plainText) || type == .text {
            if let text = value as? String { return .text(text) }
            if let data = value as? Data {
                let encoding: String.Encoding = identifier.contains("utf16") ? .utf16 : .utf8
                if let text = String(data: data, encoding: encoding) { return .text(text) }
            }
        }
        return nil
    }
}

enum ShelfImportPolicy {
    static let shelfTypes: [UTType] = [.item, .fileURL, .url, .plainText, .emailMessage]
        + ["com.apple.mail.email", "com.apple.mail.emlx", NSPasteboard.PasteboardType.color.rawValue].compactMap { UTType($0) }

    nonisolated static func isMailMessage(_ type: UTType) -> Bool {
        type.conforms(to: .emailMessage) || ["com.apple.mail.email", "com.apple.mail.emlx"].contains(type.identifier)
    }
    static let pasteboardTypes: [NSPasteboard.PasteboardType] = [.fileURL, .URL, .png, .tiff, .color, .string]
    private static let priorities: [UTType] = [.fileURL, .url, .image, .plainText]

    static func read(_ entry: NSPasteboardItem, remaining: Int) -> (NSPasteboard.PasteboardType, Data)? {
        for priority in priorities {
            if priority == .plainText, entry.types.contains(.color),
               let color = entry.data(forType: .color), color.count <= min(remaining, 256 * 1024) {
                return (.color, color)
            }
            guard let type = entry.types.first(where: { UTType($0.rawValue)?.conforms(to: priority) == true }) else { continue }
            let limit = priority == .image ? PlupoTemporaryFiles.maximumImportBytes : 256 * 1024
            guard remaining > 0, let data = entry.data(forType: type), data.count <= min(limit, remaining) else { return nil }
            return (type, data)
        }
        return nil
    }

    static func providerTypes(_ provider: NSItemProvider) -> [UTType] {
        let identifiers = provider.registeredTypeIdentifiers
        // Prefer original file references over image/text representations of the same file.
        var result: [String] = []
        for priority in priorities {
            for identifier in identifiers where UTType(identifier)?.conforms(to: priority) == true {
                if !result.contains(identifier) { result.append(identifier) }
            }
        }
        let specialized = identifiers.filter {
            (UTType($0).map(isMailMessage) == true || $0 == NSPasteboard.PasteboardType.color.rawValue)
                && !result.contains($0)
        }
        let insertAt = result.firstIndex { UTType($0)?.conforms(to: .plainText) == true } ?? result.endIndex
        result.insert(contentsOf: specialized, at: insertAt)
        if identifiers.contains(UTType.text.identifier) { result.append(UTType.text.identifier) }
        // Finder may advertise the file's content type without public.file-url.
        for identifier in identifiers {
            guard let type = UTType(identifier), type.conforms(to: .item),
                  !type.conforms(to: .text), !result.contains(identifier) else { continue }
            result.append(identifier)
        }
        return result.compactMap { UTType($0) }
    }

    static func providers(from pasteboard: NSPasteboard) -> [NSItemProvider] {
        var remaining = PlupoTemporaryFiles.maximumBatchBytes
        return (pasteboard.pasteboardItems ?? []).prefix(PlupoTemporaryFiles.maximumImportItems).compactMap { item in
            guard let (type, data) = read(item, remaining: remaining) else { return nil }
            remaining -= data.count
            let provider = NSItemProvider()
            provider.registerDataRepresentation(forTypeIdentifier: type.rawValue, visibility: .all) { completion in
                completion(data, nil)
                return nil
            }
            return provider
        }
    }
}
