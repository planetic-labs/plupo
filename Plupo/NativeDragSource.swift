import SwiftUI
import AppKit

// A real AppKit drag source reports whether the destination accepted the drop.
struct NativeDragSource: NSViewRepresentable {
    let item: ShelfItem
    let viewModel: ShelfViewModel
    var stack: ShelfViewModel.Stack? = nil
    let preview: () -> Void

    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ view: DragView, context: Context) {
        view.item = item
        view.viewModel = viewModel
        view.preview = preview
        view.stack = stack
    }

    class DragView: NSView, NSDraggingSource {
        var item: ShelfItem?
        var stack: ShelfViewModel.Stack?
        weak var viewModel: ShelfViewModel?
        var preview: (() -> Void)?
        private var mouseDownPoint: NSPoint?
        private var draggedIDs = Set<UUID>()
        private var extendsSelection = false
        private var canMoveOriginals = false
        private var sharingPicker: NSSharingServicePicker?
        private var fileReferences: [UUID: NSURL] = [:]

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            mouseDownPoint = convert(event.locationInWindow, from: nil)
            if stack != nil {
                if event.clickCount == 2 { preview?() }
                return
            }
            guard let id = item?.id, let viewModel else { return }
            extendsSelection = event.modifierFlags.contains(.command)
            if !extendsSelection && !viewModel.selectedIDs.contains(id) {
                viewModel.select(id, extending: false)
            }
            if event.clickCount == 2 { preview?() }
        }

        override func mouseUp(with event: NSEvent) {
            if stack == nil, mouseDownPoint != nil, let id = item?.id {
                viewModel?.select(id, extending: extendsSelection)
            }
            mouseDownPoint = nil
            extendsSelection = false
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start = mouseDownPoint, let item else { return }
            let point = convert(event.locationInWindow, from: nil)
            guard hypot(point.x - start.x, point.y - start.y) >= 4 else { return }
            guard let viewModel else { return }
            let candidates = stack.map { viewModel.stackItems($0) } ?? viewModel.itemsForDrag(startingAt: item.id)
            let payload = candidates.compactMap { candidate in
                candidate.pasteboardWriter().map { (candidate, $0) }
            }
            guard !payload.isEmpty else { return }
            mouseDownPoint = nil
            draggedIDs = Set(payload.map { $0.0.id })
            let temporaryDirectory = PlupoTemporaryFiles.directory.resolvingSymlinksInPath().path
            canMoveOriginals = payload.allSatisfy { entry in
                guard case .file(let url) = entry.0.content else { return false }
                return !url.resolvingSymlinksInPath().path.hasPrefix(temporaryDirectory + "/")
            }
            if canMoveOriginals {
                for (candidate, _) in payload {
                    if case .file(let url) = candidate.content,
                       let reference = (url as NSURL).fileReferenceURL() {
                        fileReferences[candidate.id] = reference as NSURL
                    }
                }
            }
            let draggingItems = payload.enumerated().map { index, entry in
                let draggingItem = NSDraggingItem(pasteboardWriter: entry.1)
                let offset = CGFloat(min(index, 3)) * 3
                draggingItem.setDraggingFrame(
                    NSRect(x: point.x - 16 + offset, y: point.y - 16 - offset, width: 32, height: 32),
                    contents: entry.0.thumbnail
                )
                return draggingItem
            }
            WindowManager.shared.dragDidBegin(source: "shelf")
            beginDraggingSession(with: draggingItems, event: event, source: self)
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            // Reordering/duplicating items inside this shelf is not a supported operation.
            guard context == .outsideApplication else { return [] }
            // AppKit filters the offered operations using the current modifier keys.
            return canMoveOriginals ? [.copy, .move] : .copy
        }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            let keepItems = PreferencesStore.shared.keepItemsAfterDrag || NSEvent.modifierFlags.contains(.shift)
            if operation.contains(.move) {
                viewModel?.finishFileMove(itemIDs: draggedIDs, references: fileReferences, keepItems: keepItems)
            } else {
                viewModel?.finishDrag(itemIDs: draggedIDs, operation: operation, keepItems: keepItems)
            }
            draggedIDs.removeAll()
            fileReferences.removeAll()
            canMoveOriginals = false
            WindowManager.shared.dragDidEnd(source: "shelf")
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            guard let item else { return nil }
            let menu = NSMenu()
            if stack != nil {
                let entry = NSMenuItem(title: "Split Stack", action: #selector(splitStack), keyEquivalent: "")
                entry.target = self
                menu.addItem(entry)
                appendShareAction(to: menu)
                appendFileActions(to: menu)
                appendZIPAction(to: menu)
                return menu
            }
            for (title, action) in [(item.isLocked ? "Unlock Item" : "Lock Item", #selector(toggleLock)),
                                    ("Quick Look", #selector(showPreview)), ("Remove", #selector(remove))] {
                let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
                entry.target = self
                menu.addItem(entry)
            }
            appendSelectionActions(to: menu, clickedID: item.id)
            if case .unavailableFile = item.content {
                let reconnect = NSMenuItem(title: "Reconnect File…", action: #selector(reconnectFile), keyEquivalent: "")
                reconnect.target = self
                menu.insertItem(reconnect, at: 1)
                return menu
            }
            appendShareAction(to: menu)
            appendFileActions(to: menu)
            appendZIPAction(to: menu)
            if case .file(let file) = item.content {
                appendOpenWith(to: menu, file: file)
                let rename = NSMenuItem(title: "Rename…", action: #selector(renameFile), keyEquivalent: "")
                rename.target = self
                menu.insertItem(rename, at: 2)
            }
            return menu
        }

        @objc private func reconnectFile() {
            if let id = item?.id { viewModel?.onReconnectFile?(id) }
        }

        @objc private func renameFile() {
            guard let item, case .file(let file) = item.content else { return }
            let alert = NSAlert()
            alert.messageText = "Rename File"
            let field = NSTextField(string: file.lastPathComponent)
            field.frame.size.width = 280
            alert.accessoryView = field
            alert.window.initialFirstResponder = field
            alert.addButton(withTitle: "Rename")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            do {
                let renamed: URL?
                do {
                    renamed = try viewModel?.renameFile(item.id, to: field.stringValue)
                } catch let error as CocoaError where error.code == .fileWriteNoPermission || error.code == .fileReadNoPermission {
                    let parent = file.deletingLastPathComponent()
                    let picker = NSOpenPanel()
                    picker.title = "Allow Access to the File’s Folder"
                    picker.message = "Select the folder containing the file to allow Plupo to rename it."
                    picker.directoryURL = parent
                    picker.canChooseFiles = false
                    picker.canChooseDirectories = true
                    guard picker.runModal() == .OK, let folder = picker.url else { return }
                    guard folder.resolvingSymlinksInPath().standardizedFileURL.path
                        == parent.resolvingSymlinksInPath().standardizedFileURL.path else { throw error }
                    let accessing = folder.startAccessingSecurityScopedResource()
                    defer { if accessing { folder.stopAccessingSecurityScopedResource() } }
                    renamed = try viewModel?.renameFile(item.id, to: field.stringValue)
                }
                if let renamed {
                    for monitor in FolderMonitors.shared.monitors + [ScreenshotMonitor.shared] {
                        monitor.ignoreRename(to: renamed)
                    }
                }
            } catch {
                let failure = NSAlert()
                failure.messageText = "Could not rename the file"
                failure.informativeText = error.localizedDescription
                failure.runModal()
            }
        }

        private func appendShareAction(to menu: NSMenu) {
            let entry = NSMenuItem(title: "Share…", action: #selector(shareItems), keyEquivalent: "")
            entry.target = self
            menu.addItem(entry)
        }

        @objc private func shareItems() {
            guard window != nil else { return }
            let payload: [Any] = contextItems.compactMap { item -> Any? in
                if case .text(let text) = item.content { return text }
                return item.exportURL
            }
            guard !payload.isEmpty else { return }
            let picker = NSSharingServicePicker(items: payload)
            sharingPicker = picker
            picker.show(relativeTo: bounds, of: self, preferredEdge: .minY)
        }

        private func appendSelectionActions(to menu: NSMenu, clickedID: UUID) {
            guard let viewModel, viewModel.selectedIDs.contains(clickedID), viewModel.selectedIDs.count > 1 else { return }
            let selected = viewModel.itemsForDrag(startingAt: clickedID)
            menu.addItem(.separator())
            let actions: [(String, Selector, Bool)] = [
                ("Lock Selected", #selector(lockSelected), selected.contains { !$0.isLocked }),
                ("Unlock Selected", #selector(unlockSelected), selected.contains { $0.isLocked }),
                ("Remove Selected", #selector(removeSelected), true)
            ]
            for (title, action, available) in actions where available {
                let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
                entry.target = self
                menu.addItem(entry)
            }
        }

        @objc private func lockSelected() { viewModel?.setSelectionLocked(true) }
        @objc private func unlockSelected() { viewModel?.setSelectionLocked(false) }
        @objc private func removeSelected() { viewModel?.removeSelection() }

        private func appendOpenWith(to menu: NSMenu, file: URL) {
            let workspace = NSWorkspace.shared
            let defaultApp = workspace.urlForApplication(toOpen: file)
            let alternatives = workspace.urlsForApplications(toOpen: file).sorted {
                FileManager.default.displayName(atPath: $0.path)
                    .localizedStandardCompare(FileManager.default.displayName(atPath: $1.path)) == .orderedAscending
            }
            let apps = (defaultApp.map { [$0] } ?? []) + alternatives
            guard !apps.isEmpty else { return }

            let submenu = NSMenu(title: "Open With")
            var seen = Set<URL>()
            for app in apps where seen.insert(app.standardizedFileURL).inserted {
                let name = FileManager.default.displayName(atPath: app.path)
                let title = app == defaultApp ? "\(name) (Default)" : name
                let entry = NSMenuItem(title: title, action: #selector(openWith(_:)), keyEquivalent: "")
                entry.target = self
                entry.representedObject = app
                entry.toolTip = app.path
                let icon = workspace.icon(forFile: app.path)
                icon.size = NSSize(width: 16, height: 16)
                entry.image = icon
                submenu.addItem(entry)
            }
            let entry = NSMenuItem(title: "Open With", action: nil, keyEquivalent: "")
            entry.submenu = submenu
            menu.insertItem(entry, at: 2)
        }

        @objc private func openWith(_ sender: NSMenuItem) {
            guard let item, case .file(let file) = item.content,
                  let app = sender.representedObject as? URL else { return }
            let accessing = file.startAccessingSecurityScopedResource()
            NSWorkspace.shared.open([file], withApplicationAt: app, configuration: .init()) { _, error in
                if accessing { file.stopAccessingSecurityScopedResource() }
                guard let error else { return }
                Task { @MainActor in
                    let alert = NSAlert()
                    alert.messageText = "Could not open \(file.lastPathComponent)"
                    alert.informativeText = error.localizedDescription
                    alert.runModal()
                }
            }
        }

        private var contextItems: [ShelfItem] {
            guard let item, let viewModel else { return [] }
            return stack.map { viewModel.stackItems($0) } ?? viewModel.itemsForDrag(startingAt: item.id)
        }

        private var fileItems: [(id: UUID, url: URL)] {
            contextItems.compactMap {
                guard case .file(let url) = $0.content else { return nil }
                return ($0.id, url)
            }
        }

        private func appendFileActions(to menu: NSMenu) {
            guard !fileItems.isEmpty else { return }
            menu.addItem(.separator())
            for (title, action) in [("Show in Finder", #selector(revealFiles)), ("Copy Path", #selector(copyPaths))] {
                let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
                entry.target = self
                menu.addItem(entry)
            }
            for (title, move) in [("Copy to", false), ("Move to", true)] {
                let submenu = NSMenu(title: title)
                for bookmark in UserDefaults.standard.array(forKey: "recentFileDestinations") as? [Data] ?? [] {
                    var stale = false
                    guard let url = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
                                             relativeTo: nil, bookmarkDataIsStale: &stale) else { continue }
                    let entry = NSMenuItem(title: url.lastPathComponent, action: #selector(transferFiles(_:)), keyEquivalent: "")
                    entry.toolTip = url.path
                    entry.target = self
                    entry.representedObject = url
                    entry.tag = move ? 1 : 0
                    submenu.addItem(entry)
                }
                if !submenu.items.isEmpty { submenu.addItem(.separator()) }
                let choose = NSMenuItem(title: "Choose Folder…", action: #selector(transferFiles(_:)), keyEquivalent: "")
                choose.target = self
                choose.tag = move ? 1 : 0
                submenu.addItem(choose)
                let entry = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                entry.submenu = submenu
                menu.addItem(entry)
            }
        }

        private func appendZIPAction(to menu: NSMenu) {
            guard !contextItems.isEmpty else { return }
            let zip = NSMenuItem(title: "Create ZIP", action: #selector(createZIP), keyEquivalent: "")
            zip.target = self
            menu.addItem(zip)
        }

        @objc private func createZIP() {
            let items = contextItems
            guard !items.isEmpty else { return }
            let folder = PlupoTemporaryFiles.directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            Task {
                do {
                    let sources = try items.map { item -> URL in
                        let source: URL?
                        if case .link(let link, _) = item.content {
                            let data = try PropertyListSerialization.data(fromPropertyList: ["URL": link.absoluteString],
                                                                          format: .xml, options: 0)
                            source = PlupoTemporaryFiles.writeExport(data, itemID: item.id, fileName: "Link.webloc")
                        } else {
                            source = item.exportURL
                        }
                        guard let source else { throw CocoaError(.fileWriteUnknown) }
                        return source
                    }
                    let archive = try await Task.detached(priority: .userInitiated) {
                        try PlupoTemporaryFiles.createZIP(from: sources, in: folder)
                    }.value
                    WindowManager.shared.addOpenedFiles([archive])
                } catch {
                    let alert = NSAlert()
                    alert.messageText = "Could not create ZIP"
                    alert.informativeText = error.localizedDescription
                    alert.runModal()
                }
            }
        }

        @objc private func revealFiles() {
            NSWorkspace.shared.activateFileViewerSelecting(fileItems.map(\.url))
        }

        @objc private func copyPaths() {
            let paths = fileItems.map { $0.url.path }.joined(separator: "\n")
            guard !paths.isEmpty else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(paths, forType: .string)
        }

        @objc private func transferFiles(_ sender: NSMenuItem) {
            let files = fileItems
            guard !files.isEmpty else { return }
            let destination: URL
            if let recent = sender.representedObject as? URL {
                destination = recent
            } else {
                let picker = NSOpenPanel()
                picker.canChooseFiles = false
                picker.canChooseDirectories = true
                picker.canCreateDirectories = true
                picker.prompt = sender.tag == 1 ? "Move" : "Copy"
                guard picker.runModal() == .OK, let selected = picker.url else { return }
                destination = selected
            }

            let accessing = destination.startAccessingSecurityScopedResource()
            defer { if accessing { destination.stopAccessingSecurityScopedResource() } }
            let move = sender.tag == 1
            var moved: [UUID: URL] = [:]
            var transferred = false
            var errors: [String] = []
            for file in files {
                let accessingSource = file.url.startAccessingSecurityScopedResource()
                defer { if accessingSource { file.url.stopAccessingSecurityScopedResource() } }
                let target = destination.appendingPathComponent(file.url.lastPathComponent)
                do {
                    if move {
                        try FileManager.default.moveItem(at: file.url, to: target)
                        moved[file.id] = target
                    } else {
                        try FileManager.default.copyItem(at: file.url, to: target)
                    }
                    transferred = true
                } catch {
                    errors.append("\(file.url.lastPathComponent): \(error.localizedDescription)")
                }
            }
            if !moved.isEmpty {
                viewModel?.finishFileMove(itemIDs: Set(moved.keys),
                                          references: moved.mapValues { $0 as NSURL },
                                          keepItems: PreferencesStore.shared.keepItemsAfterDrag)
            }
            if transferred, let bookmark = try? destination.bookmarkData(options: .withSecurityScope) {
                let defaults = UserDefaults.standard
                let recent = defaults.array(forKey: "recentFileDestinations") as? [Data] ?? []
                let previous = recent.filter {
                    var stale = false
                    let url = try? URL(resolvingBookmarkData: $0, options: [.withSecurityScope, .withoutUI],
                                       relativeTo: nil, bookmarkDataIsStale: &stale)
                    return url?.standardizedFileURL != destination.standardizedFileURL
                }
                defaults.set(Array(([bookmark] + previous).prefix(5)), forKey: "recentFileDestinations")
            }
            if !errors.isEmpty {
                let alert = NSAlert()
                alert.messageText = move ? "Some files couldn’t be moved" : "Some files couldn’t be copied"
                alert.informativeText = errors.joined(separator: "\n")
                alert.runModal()
            }
        }

        @objc private func splitStack() { if let stack { viewModel?.splitStack(stack.id) } }
        @objc private func toggleLock() { if let item { viewModel?.toggleLock(for: item) } }
        @objc private func showPreview() { preview?() }
        @objc private func remove() { if let item { viewModel?.removeItem(item) } }
    }
}
