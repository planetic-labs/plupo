import AppKit
import Combine
import UniformTypeIdentifiers

final class ScreenshotMonitor: ObservableObject {
    static let shared = ScreenshotMonitor { screenshots in
        WindowManager.shared.addMonitoredItems(screenshots)
    }

    static let downloads = folderMonitor()

    static func folderMonitor(id: UUID? = nil) -> ScreenshotMonitor {
        ScreenshotMonitor(screenshotsOnly: false, folderID: id, onGroupedImport: { files, previous in
            WindowManager.shared.addToMonitoredFolderStack(files, continuing: previous)
        }) { files in
            WindowManager.shared.addMonitoredItems(files, asStack: true)
        }
    }

    @Published private(set) var folder: URL?
    @Published private(set) var isMonitoring = false
    @Published private(set) var detectedScreenshot = false
    @Published private(set) var errorMessage: String?

    @Published var extensions = "" {
        didSet {
            defaults.set(extensions, forKey: "\(bookmarkKey).extensions")
            allowedExtensions = Set(extensions.lowercased().split {
                $0.isWhitespace || $0 == "," || $0 == ";"
            }.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")) }.filter { !$0.isEmpty })
        }
    }
    @Published var processingDelay = 0.8 {
        didSet { defaults.set(processingDelay, forKey: "\(bookmarkKey).processingDelay") }
    }

    @Published var useSingleStack = false {
        didSet {
            defaults.set(useSingleStack, forKey: "\(bookmarkKey).singleStack")
            if !useSingleStack { resetGroup() }
        }
    }

    private let folderID: UUID?
    private let screenshotsOnly: Bool
    private let defaults: UserDefaults
    var onLatestScreenshot: ((ShelfItem) -> Void)?
    private let onImport: ([ShelfItem]) -> Void
    private let onGroupedImport: (([ShelfItem], UUID?) -> UUID)?
    private var groupKey: String { "\(bookmarkKey).groupID" }
    private var legacyMembersKey: String { "\(bookmarkKey).stackMembers" }
    private var bookmarkKey: String {
        if let folderID { return "monitoredFolderBookmark.\(folderID)" }
        return screenshotsOnly ? "screenshotFolderBookmark" : "monitoredFolderBookmark"
    }
    private var enabledKey: String {
        if let folderID { return "folderMonitoringEnabled.\(folderID)" }
        return screenshotsOnly ? "screenshotMonitoringEnabled" : "folderMonitoringEnabled"
    }
    private var stopPolling: (() -> Void)?
    private var hasFolderAccess = false
    private var generation = UUID()
    private var isScanning = false
    private let scanQueue = DispatchQueue(label: "org.plupo.folder-scan", qos: .utility)
    private var allowedExtensions = Set<String>()
    private var folderIdentity: ShelfItem.FileIdentity?
    private var folderPath: URL?

    private var knownFiles: [URL: FolderInspection.FileSnapshot] = [:]
    private var unreadableAtStart = Set<URL>()
    private var ignoredRenames = Set<URL>()
    private var pendingFiles: [URL: Date] = [:]
    private var importedFiles: [URL: FolderInspection.Incarnation] = [:]
    private var fileSnapshots: [URL: FolderInspection.FileSnapshot] = [:]
    private var readyBatch: [ShelfItem] = []
    private var batchDeadline: Date?

    init(defaults: UserDefaults = .standard, screenshotsOnly: Bool = true, folderID: UUID? = nil,
         onGroupedImport: (([ShelfItem], UUID?) -> UUID)? = nil,
         onImport: @escaping ([ShelfItem]) -> Void) {
        self.folderID = folderID
        self.screenshotsOnly = screenshotsOnly
        self.defaults = defaults
        self.onImport = onImport
        self.onGroupedImport = onGroupedImport
    }

    func restore() {
        processingDelay = min(10, max(0, defaults.object(forKey: "\(bookmarkKey).processingDelay") as? Double ?? 0.8))
        extensions = defaults.string(forKey: "\(bookmarkKey).extensions") ?? ""
        useSingleStack = defaults.bool(forKey: "\(bookmarkKey).singleStack")
        guard let bookmark = defaults.data(forKey: bookmarkKey) else { return }
        do {
            let resolved = try FileBookmarkAccess.readOnly.resolve(bookmark, withoutMounting: false)
            let url = resolved.url
            folder = url
            if resolved.isStale {
                let accessing = url.startAccessingSecurityScopedResource()
                defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                defaults.set(try makeBookmark(for: url), forKey: bookmarkKey)
            }
            if defaults.bool(forKey: enabledKey) { setEnabled(true) }
        } catch {
            errorMessage = String(localized: "monitoring.access.restore", defaultValue: "Choose the folder again to restore access.")
        }
    }

    @discardableResult
    func chooseFolder(excluding folders: [URL] = []) -> Bool {
        let panel = NSOpenPanel()
        panel.title = screenshotsOnly ? String(localized: "monitoring.screenshots.choose", defaultValue: "Choose the Folder Where macOS Saves Screenshots") : String(localized: "monitoring.folder.choose", defaultValue: "Choose a Folder to Monitor")
        panel.prompt = String(localized: "monitoring.folder.confirm", defaultValue: "Monitor Folder")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = folder ?? FileManager.default.urls(for: screenshotsOnly ? .desktopDirectory : .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        guard !folders.contains(where: { Self.sameFolder($0, url) }) else {
            errorMessage = String(localized: "monitoring.folder.duplicate", defaultValue: "That folder is already configured.")
            return false
        }

        do {
            let bookmark = try makeBookmark(for: url)
            let resolved = try FileBookmarkAccess.readOnly.resolve(bookmark, withoutMounting: false).url
            defaults.set(bookmark, forKey: bookmarkKey)
            if folder.map({ !Self.sameFolder($0, resolved) }) ?? true {
                resetGroup()
            }
            setEnabled(true, updatingFolder: resolved)
            return true
        } catch {
            errorMessage = String(localized: "monitoring.error.save", defaultValue: "Plupo could not save access to that folder. Choose it again.")
            return false
        }
    }

    func setEnabled(_ enabled: Bool, updatingFolder: URL? = nil) {
        stop()
        if let updatingFolder { folder = updatingFolder }
        errorMessage = nil
        detectedScreenshot = false
        defaults.set(enabled, forKey: enabledKey)
        guard enabled, let folder else { return }
        Task { [weak self, expected = generation] in
            guard let self, self.generation == expected else { return }
            do {
                try await self.beginMonitoring(in: folder)
            } catch {
                self.errorMessage = String(localized: "monitoring.error.read", defaultValue: "Plupo could not read the selected folder. Choose it again.")
            }
        }
    }

    func start(in folder: URL) async throws {
        stop()
        try await beginMonitoring(in: folder)
    }

    private func beginMonitoring(in folder: URL) async throws {
        self.folder = folder
        let expected = generation
        let baseline = await Self.backgroundScan(on: scanQueue) {
            Self.withFolderAccess(folder) {
                Result {
                    let path = folder.resolvingSymlinksInPath().standardizedFileURL
                    return (try FolderInspection.files(in: folder), path, ShelfItem.FileIdentity(path))
                }
            }
        }
        guard generation == expected else { return }
        let (listing, path, identity) = try baseline.get()
        knownFiles = listing.regular
        unreadableAtStart = listing.unreadable
        folderPath = path
        folderIdentity = identity
        hasFolderAccess = folder.startAccessingSecurityScopedResource()
        let key = FolderPollingSource.Key(path: folderPath ?? folder.standardizedFileURL, identity: folderIdentity)
        stopPolling = FolderPollingSource.subscribe(to: key, folder: folder) { [weak self] result, listedFolder in
            self?.scan(result, listedFolder: listedFolder)
        }
        isMonitoring = true
    }

    func stop() {
        generation = UUID()
        isScanning = false
        stopPolling?()
        stopPolling = nil
        flushBatch()
        if hasFolderAccess { folder?.stopAccessingSecurityScopedResource() }
        hasFolderAccess = false
        folderIdentity = nil
        folderPath = nil
        isMonitoring = false
        knownFiles.removeAll()
        unreadableAtStart.removeAll()
        ignoredRenames.removeAll()
        pendingFiles.removeAll()
        fileSnapshots.removeAll()
        importedFiles.removeAll()
    }

    private func resetGroup() {
        defaults.removeObject(forKey: groupKey)
        defaults.removeObject(forKey: legacyMembersKey)
    }

    // Migrate before the user can split a restored group or remove one of its members.
    func migrateGroup(in model: ShelfViewModel) {
        guard useSingleStack, defaults.string(forKey: groupKey) == nil,
              let members = defaults.stringArray(forKey: legacyMembersKey) else { return }
        let ids = Set(members.compactMap(UUID.init(uuidString:)))
        if let id = model.migrateFolderGroup(members: ids) {
            defaults.set(id.uuidString, forKey: groupKey)
        }
        defaults.removeObject(forKey: legacyMembersKey)
    }

    private func flushBatch() {
        let batch = readyBatch
        readyBatch = []
        batchDeadline = nil
        guard !batch.isEmpty else { return }
        if useSingleStack, let onGroupedImport {
            let previous = defaults.string(forKey: groupKey).flatMap(UUID.init(uuidString:))
            let id = onGroupedImport(batch, previous)
            if previous != id { defaults.set(id.uuidString, forKey: groupKey) }
        } else {
            onImport(batch)
        }
    }

    func ignoreRename(to url: URL) {
        if isMonitoring, let folder, Self.sameFolder(folder, url.deletingLastPathComponent()) {
            ignoredRenames.insert(folder.appendingPathComponent(url.lastPathComponent))
        }
    }

    func removeFolder() {
        stop()
        folder = nil
        extensions = ""
        useSingleStack = false
        processingDelay = 0.8
        errorMessage = nil
        for key in [bookmarkKey, enabledKey, "\(bookmarkKey).extensions", "\(bookmarkKey).singleStack", "\(bookmarkKey).processingDelay"] {
            defaults.removeObject(forKey: key)
        }
    }

    private func makeBookmark(for url: URL) throws -> Data {
        try FileBookmarkAccess.readOnly.bookmark(for: url)
    }

    private nonisolated static func backgroundScan<T: Sendable>(on queue: DispatchQueue,
                                                                 _ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: work()) }
        }
    }

    private nonisolated static func withFolderAccess<T>(_ folder: URL, perform: () -> T) -> T {
        let accessing = folder.startAccessingSecurityScopedResource()
        defer { if accessing { folder.stopAccessingSecurityScopedResource() } }
        return perform()
    }

    private func sharesFolder(with other: ScreenshotMonitor) -> Bool {
        guard other !== self, other.isMonitoring else { return false }
        if let folderPath, folderPath == other.folderPath { return true }
        guard let folderIdentity, let otherIdentity = other.folderIdentity else { return false }
        return folderIdentity.identifiesSameObject(as: otherIdentity)
    }

    private func scan(_ result: Result<FolderInspection.Listing, Error>, listedFolder: URL) {
        guard let folder, !isScanning else { return }
        guard case .success(let listing) = result else {
            stop()
            errorMessage = String(localized: "monitoring.error.access", defaultValue: "Plupo lost access to the selected folder. Choose it again.")
            return
        }
        isScanning = true
        let expected = generation
        let known = knownFiles
        let pending = Set(pendingFiles.keys)
        let monitorScreenshots = screenshotsOnly
        let filter = allowedExtensions
        let preferScreenshotMonitor = !screenshotsOnly && sharesFolder(with: Self.shared)
        let queue = scanQueue
        Task { [weak self] in
            let inspection = await Self.backgroundScan(on: queue) {
                Self.withFolderAccess(folder) {
                    let files = folder == listedFolder ? listing : listing.rebased(to: folder)
                    return FolderInspection.inspect(files, known: known, pending: pending,
                                                    screenshotsOnly: monitorScreenshots,
                                                    filter: filter, deferScreenshots: preferScreenshotMonitor)
                }
            }
            guard let self, self.generation == expected else { return }
            self.isScanning = false
            guard self.allowedExtensions == filter,
                  preferScreenshotMonitor == (!self.screenshotsOnly && self.sharesFolder(with: Self.shared))
            else { return }
            Self.withFolderAccess(folder) { self.apply(inspection) }
        }
    }

    private func apply(_ inspection: FolderInspection.Inspection) {
        let currentFiles = inspection.files.regular
        let unreadable = inspection.files.unreadable
        let now = Date()
        for (url, snapshot) in currentFiles where knownFiles[url]?.incarnation != snapshot.incarnation {
            let wasPresentAtStart = unreadableAtStart.remove(url) != nil
            if ignoredRenames.remove(url) == nil && !wasPresentAtStart {
                pendingFiles[url] = now.addingTimeInterval(5)
                fileSnapshots[url] = nil
            }
        }
        unreadableAtStart.formIntersection(unreadable)
        knownFiles = currentFiles.merging(knownFiles.filter { unreadable.contains($0.key) }) { current, _ in current }
        importedFiles = importedFiles.filter { currentFiles[$0.key]?.incarnation == $0.value || unreadable.contains($0.key) }
        let otherMonitors = screenshotsOnly
            ? FolderMonitors.shared.monitors
            : [Self.shared] + FolderMonitors.shared.monitors
        var otherImports = Set<FolderInspection.Incarnation>()
        if !pendingFiles.isEmpty {
            for monitor in otherMonitors where sharesFolder(with: monitor) {
                otherImports.formUnion(monitor.importedFiles.values)
            }
        }
        var imported: [ShelfItem] = []
        var latestScreenshot: (item: ShelfItem, modified: Date)?
        let sharedScreenshotFolder = !screenshotsOnly && sharesFolder(with: Self.shared)
        for (url, deadline) in pendingFiles.sorted(by: { $0.key.lastPathComponent < $1.key.lastPathComponent }) {
            guard let snapshot = currentFiles[url] else {
                if now >= deadline { pendingFiles[url] = nil; fileSnapshots[url] = nil }
                continue
            }
            if otherImports.contains(snapshot.incarnation) {
                pendingFiles[url] = nil
                fileSnapshots[url] = nil
                continue
            }
            switch inspection.candidates[url] ?? .retry {
            case .excluded:
                pendingFiles[url] = nil
                fileSnapshots[url] = nil
            case .retry:
                if now >= deadline { pendingFiles[url] = nil; fileSnapshots[url] = nil }
            case .screenshot(let screenshot):
                let item = ShelfItem(content: .image(screenshot.data, name: url.lastPathComponent))
                if latestScreenshot.map({ screenshot.modified > $0.modified }) ?? true {
                    latestScreenshot = (item, screenshot.modified)
                }
                pendingFiles[url] = nil
                importedFiles[url] = snapshot.incarnation
                imported.append(item)
            case .regular(let info):
                let previous = fileSnapshots.updateValue(info, forKey: url)
                let mightBeScreenshot = sharedScreenshotFolder
                    && UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
                if previous == info && (!mightBeScreenshot || now >= deadline) {
                    pendingFiles[url] = nil
                    fileSnapshots[url] = nil
                    importedFiles[url] = snapshot.incarnation
                    imported.append(ShelfItem(content: .file(url)))
                } else if now >= deadline && previous != info {
                    pendingFiles[url] = nil
                    fileSnapshots[url] = nil
                }
            }
        }
        if screenshotsOnly {
            if let latestScreenshot {
                onLatestScreenshot?(latestScreenshot.item)
                detectedScreenshot = true
                onImport(imported)
            }
        } else {
            if !imported.isEmpty {
                readyBatch.append(contentsOf: imported)
                if batchDeadline == nil { batchDeadline = now.addingTimeInterval(processingDelay) }
            }
            if let batchDeadline, now >= batchDeadline { flushBatch() }
        }
    }

    private static func sameFolder(_ first: URL, _ second: URL) -> Bool {
        if first.resolvingSymlinksInPath().standardizedFileURL
            == second.resolvingSymlinksInPath().standardizedFileURL { return true }
        let keys: Set<URLResourceKey> = [.fileResourceIdentifierKey, .volumeIdentifierKey]
        guard let a = try? first.resourceValues(forKeys: keys),
              let b = try? second.resourceValues(forKeys: keys),
              let identity = a.fileResourceIdentifier, let volume = a.volumeIdentifier else { return false }
        return identity.isEqual(b.fileResourceIdentifier) && volume.isEqual(b.volumeIdentifier)
    }


}

final class FolderMonitors: ObservableObject {
    static let shared = FolderMonitors()

    struct Entry: Identifiable {
        let id: UUID
        let monitor: ScreenshotMonitor
    }

    @Published private(set) var entries: [Entry] = []
    @Published private(set) var errorMessage: String?
    let legacy = ScreenshotMonitor.downloads
    private let idsKey = "monitoredFolderIDs"

    var monitors: [ScreenshotMonitor] { [legacy] + entries.map(\.monitor) }

    func restore() {
        legacy.restore()
        entries = (UserDefaults.standard.stringArray(forKey: idsKey) ?? [])
            .compactMap(UUID.init(uuidString:))
            .map { id in
                let entry = makeEntry(id)
                entry.monitor.restore()
                return entry
            }
        let manager = WindowManager.shared
        if manager.savedShelf.loadResult != .failed {
            for monitor in monitors { monitor.migrateGroup(in: manager.shelfViewModel) }
        }
    }

    func stop() {
        monitors.forEach { $0.stop() }
    }

    func add() {
        let entry = makeEntry(UUID())
        errorMessage = nil
        guard entry.monitor.chooseFolder(excluding: monitors.compactMap(\.folder)) else {
            errorMessage = entry.monitor.errorMessage
            return
        }
        entries.append(entry)
        saveIDs()
    }

    func remove(_ monitor: ScreenshotMonitor) {
        monitor.removeFolder()
        entries.removeAll { $0.monitor === monitor }
        saveIDs()
    }

    func otherFolders(than monitor: ScreenshotMonitor) -> [URL] {
        monitors.filter { $0 !== monitor }.compactMap(\.folder)
    }

    private func saveIDs() {
        UserDefaults.standard.set(entries.map { $0.id.uuidString }, forKey: idsKey)
    }

    private func makeEntry(_ id: UUID) -> Entry {
        Entry(id: id, monitor: ScreenshotMonitor.folderMonitor(id: id))
    }
}
