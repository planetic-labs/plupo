import AppKit
import Combine
import ImageIO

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
        didSet { defaults.set(extensions, forKey: "\(bookmarkKey).extensions") }
    }
    @Published var useSingleStack = false {
        didSet {
            defaults.set(useSingleStack, forKey: "\(bookmarkKey).singleStack")
            if !useSingleStack { defaults.removeObject(forKey: stackMembersKey) }
        }
    }

    private let folderID: UUID?
    private let screenshotsOnly: Bool
    private let defaults: UserDefaults
    private let onImport: ([ShelfItem]) -> Void
    private let onGroupedImport: (([ShelfItem], [UUID]) -> [UUID])?
    private var stackMembersKey: String { "\(bookmarkKey).stackMembers" }
    private var bookmarkKey: String {
        if let folderID { return "monitoredFolderBookmark.\(folderID)" }
        return screenshotsOnly ? "screenshotFolderBookmark" : "monitoredFolderBookmark"
    }
    private var enabledKey: String {
        if let folderID { return "folderMonitoringEnabled.\(folderID)" }
        return screenshotsOnly ? "screenshotMonitoringEnabled" : "folderMonitoringEnabled"
    }
    private var timer: Timer?
    private var hasFolderAccess = false
    private var knownFiles = Set<URL>()
    private var pendingFiles: [URL: Date] = [:]
    private var importedURLs = Set<URL>()
    private var fileSnapshots: [URL: FileSnapshot] = [:]
    private var readyBatch: [ShelfItem] = []
    private var batchDeadline: Date?

    private struct FileSnapshot: Equatable {
        let size: Int
        let modified: Date?
    }

    init(defaults: UserDefaults = .standard, screenshotsOnly: Bool = true, folderID: UUID? = nil,
         onGroupedImport: (([ShelfItem], [UUID]) -> [UUID])? = nil,
         onImport: @escaping ([ShelfItem]) -> Void) {
        self.folderID = folderID
        self.screenshotsOnly = screenshotsOnly
        self.defaults = defaults
        self.onImport = onImport
        self.onGroupedImport = onGroupedImport
    }

    func restore() {
        extensions = defaults.string(forKey: "\(bookmarkKey).extensions") ?? ""
        useSingleStack = defaults.bool(forKey: "\(bookmarkKey).singleStack")
        guard let bookmark = defaults.data(forKey: bookmarkKey) else { return }
        do {
            var stale = false
            let url = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
                              relativeTo: nil, bookmarkDataIsStale: &stale)
            folder = url
            if stale {
                let accessing = url.startAccessingSecurityScopedResource()
                defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                defaults.set(try makeBookmark(for: url), forKey: bookmarkKey)
            }
            if defaults.bool(forKey: enabledKey) { setEnabled(true) }
        } catch {
            errorMessage = "Choose the folder again to restore access."
        }
    }

    @discardableResult
    func chooseFolder(excluding folders: [URL] = []) -> Bool {
        let panel = NSOpenPanel()
        panel.title = screenshotsOnly ? "Choose the Folder Where macOS Saves Screenshots" : "Choose a Folder to Monitor"
        panel.prompt = "Monitor Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = folder ?? FileManager.default.urls(for: screenshotsOnly ? .desktopDirectory : .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        guard !folders.contains(where: { Self.sameFolder($0, url) }) else {
            errorMessage = "That folder is already configured."
            return false
        }

        do {
            let bookmark = try makeBookmark(for: url)
            var stale = false
            let resolved = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
                                   relativeTo: nil, bookmarkDataIsStale: &stale)
            defaults.set(bookmark, forKey: bookmarkKey)
            stop()
            if folder.map({ !Self.sameFolder($0, resolved) }) ?? true {
                defaults.removeObject(forKey: stackMembersKey)
            }
            folder = resolved
            setEnabled(true)
            return true
        } catch {
            errorMessage = "Plupo could not save access to that folder. Choose it again."
            return false
        }
    }

    func setEnabled(_ enabled: Bool) {
        stop()
        errorMessage = nil
        detectedScreenshot = false
        defaults.set(enabled, forKey: enabledKey)
        guard enabled, let folder else { return }
        do {
            try start(in: folder)
        } catch {
            errorMessage = "Plupo could not read the selected folder. Choose it again."
        }
    }

    func start(in folder: URL) throws {
        stop()
        self.folder = folder
        hasFolderAccess = folder.startAccessingSecurityScopedResource()
        do {
            knownFiles = try files(in: folder)
        } catch {
            stop()
            throw error
        }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.scan() }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        isMonitoring = true
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        flushBatch()
        if hasFolderAccess { folder?.stopAccessingSecurityScopedResource() }
        hasFolderAccess = false
        isMonitoring = false
        knownFiles.removeAll()
        pendingFiles.removeAll()
        fileSnapshots.removeAll()
        importedURLs.removeAll()
    }

    private func flushBatch() {
        let batch = readyBatch
        readyBatch = []
        batchDeadline = nil
        guard !batch.isEmpty else { return }
        if useSingleStack, let onGroupedImport {
            let previous = (defaults.stringArray(forKey: stackMembersKey) ?? []).compactMap(UUID.init(uuidString:))
            let members = onGroupedImport(batch, previous)
            defaults.set(members.map(\.uuidString), forKey: stackMembersKey)
        } else {
            onImport(batch)
        }
    }

    func ignoreRename(to url: URL) {
        if isMonitoring, let folder, Self.sameFolder(folder, url.deletingLastPathComponent()) {
            knownFiles.insert(folder.appendingPathComponent(url.lastPathComponent))
        }
    }

    func removeFolder() {
        stop()
        folder = nil
        extensions = ""
        useSingleStack = false
        errorMessage = nil
        for key in [bookmarkKey, enabledKey, "\(bookmarkKey).extensions", "\(bookmarkKey).singleStack", stackMembersKey] {
            defaults.removeObject(forKey: key)
        }
    }

    private func makeBookmark(for url: URL) throws -> Data {
        try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess])
    }

    private func files(in folder: URL) throws -> Set<URL> {
        Set(try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                        options: [.skipsHiddenFiles]))
    }

    private func scan() {
        guard let folder else { return }
        do {
            let currentFiles = try files(in: folder)
            let now = Date()
            for url in currentFiles.subtracting(knownFiles) {
                pendingFiles[url] = now.addingTimeInterval(5)
            }
            knownFiles = currentFiles

            importedURLs.formIntersection(currentFiles)
            let otherMonitors = screenshotsOnly
                ? FolderMonitors.shared.monitors
                : [Self.shared] + FolderMonitors.shared.monitors
            let sameFolderMonitors = otherMonitors.filter {
                $0 !== self && $0.isMonitoring && $0.folder.map { Self.sameFolder($0, folder) } == true
            }
            let sharedScreenshotFolder = sameFolderMonitors.contains { $0 === Self.shared }
            let allowedExtensions = Set(extensions.lowercased().split(whereSeparator: {
                $0.isWhitespace || $0 == "," || $0 == ";"
            }).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")) }.filter { !$0.isEmpty })
            var imported: [ShelfItem] = []
            // A file can appear before macOS finishes writing its image and metadata.
            for (url, deadline) in pendingFiles.sorted(by: { $0.key.lastPathComponent < $1.key.lastPathComponent }) {
                if !currentFiles.contains(url)
                    || sameFolderMonitors.contains(where: { monitor in
                        monitor.importedURLs.contains { $0.lastPathComponent == url.lastPathComponent }
                    }) {
                    pendingFiles[url] = nil
                    fileSnapshots[url] = nil
                } else if screenshotsOnly, let screenshot = Self.readScreenshot(at: url) {
                    pendingFiles[url] = nil
                    importedURLs.insert(url)
                    imported.append(screenshot)
                } else if !screenshotsOnly {
                    if !allowedExtensions.isEmpty && !allowedExtensions.contains(url.pathExtension.lowercased()) {
                        pendingFiles[url] = nil
                        fileSnapshots[url] = nil
                    } else if let file = readyFile(at: url, deferScreenshotsToOtherMonitor: sharedScreenshotFolder) {
                        pendingFiles[url] = nil
                        fileSnapshots[url] = nil
                        importedURLs.insert(url)
                        imported.append(file)
                    }
                } else if now >= deadline {
                    pendingFiles[url] = nil
                }
            }
            if screenshotsOnly {
                if let latest = imported.last {
                    if PreferencesStore.shared.copyNewScreenshots,
                       case .image(let data, _) = latest.content,
                       let source = CGImageSourceCreateWithData(data as CFData, nil),
                       let type = CGImageSourceGetType(source) {
                        let entry = NSPasteboardItem()
                        if entry.setData(data, forType: NSPasteboard.PasteboardType(type as String)) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.writeObjects([entry])
                        }
                    }
                    detectedScreenshot = true
                    onImport(imported)
                }
            } else {
                if !imported.isEmpty {
                    readyBatch.append(contentsOf: imported)
                    if batchDeadline == nil { batchDeadline = now.addingTimeInterval(0.8) }
                }
                if let batchDeadline, now >= batchDeadline { flushBatch() }
            }
        } catch {
            stop()
            errorMessage = "Plupo lost access to the selected folder. Choose it again."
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

    private static func isScreenshot(_ url: URL) -> Bool {
        getxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, XATTR_NOFOLLOW) > 0
    }

    private func readyFile(at url: URL, deferScreenshotsToOtherMonitor: Bool) -> ShelfItem? {
        let incompleteExtensions = ["download", "crdownload", "part", "partial", "tmp"]
        guard !incompleteExtensions.contains(url.pathExtension.lowercased()),
              let values = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey,
                                                             .fileSizeKey, .contentModificationDateKey]),
              values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize else {
            pendingFiles[url] = nil
            fileSnapshots[url] = nil
            return nil
        }
        if deferScreenshotsToOtherMonitor && Self.isScreenshot(url) {
            pendingFiles[url] = nil
            fileSnapshots[url] = nil
            return nil
        }
        let snapshot = FileSnapshot(size: size, modified: values.contentModificationDate)
        let previous = fileSnapshots.updateValue(snapshot, forKey: url)
        guard snapshot == previous else { return nil }
        return ShelfItem(content: .file(url))
    }

    private static func readScreenshot(at url: URL) -> ShelfItem? {
        guard isScreenshot(url),
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true,
              let data = try? Data(contentsOf: url),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { return nil }
        return ShelfItem(content: .image(data, name: url.lastPathComponent))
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
