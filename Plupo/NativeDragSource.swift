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

    class DragView: NSView, NSDraggingSource, NSSharingServicePickerDelegate, NSSharingServiceDelegate {
        var item: ShelfItem?
        var stack: ShelfViewModel.Stack?
        weak var viewModel: ShelfViewModel?
        var preview: (() -> Void)?
        private var mouseDownPoint: NSPoint?
        private var hasPreparedDrag = false
        private var draggedIDs = Set<UUID>()
        private var extendsSelection = false
        private var canMoveOriginals = false
        private var sharingPicker: NSSharingServicePicker?
        private var dragAccess: ScopedFileAccess?
        private var shareAccess: ScopedFileAccess?
        private var fileReferences: [UUID: ShelfViewModel.MoveReference] = [:]

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            mouseDownPoint = convert(event.locationInWindow, from: nil)
            hasPreparedDrag = false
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

        private func prewarmDragExports() {
            let sources = contextItems.compactMap { item -> ShelfItem.ExportSource? in
                switch item.content {
                case .image, .text: return item.exportSource
                default: return nil
                }
            }
            guard !sources.isEmpty else { return }
            Task.detached(priority: .userInitiated) {
                for source in sources { _ = try? source.prepare() }
            }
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
            let distance = hypot(point.x - start.x, point.y - start.y)
            guard distance >= 4 else {
                if distance > 0 && !hasPreparedDrag {
                    hasPreparedDrag = true
                    prewarmDragExports()
                }
                return
            }
            guard let viewModel else { return }
            let candidates = stack.map { viewModel.stackItems($0) } ?? viewModel.itemsForDrag(startingAt: item.id)
            var missing: [ShelfItem] = []
            let payload = candidates.compactMap { candidate -> (ShelfItem, NSPasteboardWriting)? in
                guard let writer = candidate.pasteboardWriter() else { missing.append(candidate); return nil }
                return (candidate, writer)
            }
            mouseDownPoint = nil
            guard missing.isEmpty else { viewModel.reportIncompleteExport(missing, total: candidates.count); return }
            guard !payload.isEmpty else { return }
            draggedIDs = Set(payload.map { $0.0.id })
            fileReferences.removeAll()
            for (candidate, _) in payload {
                guard case .file(let url) = candidate.content,
                      (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true,
                      PlupoTemporaryFiles.kind(of: url) == .original else { continue }
                fileReferences[candidate.id] = ShelfViewModel.MoveReference(url: url)
            }
            canMoveOriginals = payload.count == candidates.count && fileReferences.count == payload.count
            var seenFiles = Set<ShelfItem.FileIdentity>()
            let uniquePayload = payload.filter { entry in
                guard let identity = entry.0.fileIdentity else { return true }
                return seenFiles.insert(identity).inserted
            }
            dragAccess = ScopedFileAccess(uniquePayload.compactMap { entry in
                if case .file(let url) = entry.0.content { return url }
                return nil
            })
            let draggingItems = uniquePayload.enumerated().map { index, entry in
                let draggingItem = NSDraggingItem(pasteboardWriter: entry.1)
                let offset = CGFloat(min(index, 3)) * 3
                draggingItem.setDraggingFrame(
                    NSRect(x: point.x - 16 + offset, y: point.y - 16 - offset, width: 32, height: 32),
                    contents: entry.0.thumbnail
                )
                return draggingItem
            }
            WindowManager.shared.dragDidBegin(source: .shelf)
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
                viewModel?.finishDraggedFileMove(itemIDs: draggedIDs, references: fileReferences, keepItems: keepItems)
            } else {
                viewModel?.finishDrag(itemIDs: draggedIDs, operation: operation, keepItems: keepItems)
            }
            draggedIDs.removeAll()
            fileReferences.removeAll()
            canMoveOriginals = false
            dragAccess = nil
            WindowManager.shared.dragDidEnd(source: .shelf)
        }

        private func actionItem(_ title: String, _ action: Selector, symbol: String? = nil) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            let icon = symbol ?? actionSymbol(action)
            item.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
            return item
        }

        private func actionSymbol(_ action: Selector) -> String {
            switch action {
            case #selector(showPreview): "eye"
            case #selector(revealFiles): "folder"
            case #selector(copyPaths): "doc.on.doc"
            case #selector(shareItems): "square.and.arrow.up"
            case #selector(renameFile): "character.cursor.ibeam"
            case #selector(createZIP): "doc.zipper"
            case #selector(moveOriginalsToTrash): "trash"
            case #selector(remove), #selector(removeSelected): "minus.circle"
            case #selector(splitStack): "square.stack"
            case #selector(toggleLock), #selector(lockSelected): "lock"
            case #selector(unlockSelected): "lock.open"
            case #selector(reconnectFile): "link"
            case #selector(keepTemporaryFile): "archivebox"
            case #selector(saveTemporaryFileAs): "square.and.arrow.down"
            case #selector(openUserActionsFolder), #selector(transferFiles(_:)): "folder"
            default: "ellipsis.circle"
            }
        }

        private func addSection(_ title: String, items: NSMenu, to menu: NSMenu) {
            guard !items.items.isEmpty else { return }
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            menu.addItem(.sectionHeader(title: title))
            while let entry = items.items.first {
                items.removeItem(entry)
                menu.addItem(entry)
            }
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            guard let item else { return nil }
            let menu = NSMenu()
            let general = NSMenu()
            if stack == nil, case .file(let file) = item.content {
                appendOpenWith(to: menu, file: file)
            }
            if !fileItems.isEmpty {
                let reveal = actionItem(String(localized: "files.reveal", defaultValue: "Show in Finder"), #selector(revealFiles))
                let workspace = NSWorkspace.shared
                if let finder = workspace.urlForApplication(withBundleIdentifier: "com.apple.finder") {
                    let icon = workspace.icon(forFile: finder.path)
                    icon.size = NSSize(width: 16, height: 16)
                    reveal.image = icon
                }
                menu.addItem(reveal)
            }
            if stack == nil {
                menu.addItem(actionItem(String(localized: "preview.quickLook", defaultValue: "Quick Look"), #selector(showPreview)))
            }

            let needsReconnect: Bool
            if case .unavailableFile = item.content { needsReconnect = stack == nil }
            else { needsReconnect = false }
            if needsReconnect {
                menu.addItem(actionItem(String(localized: "files.reconnect.action", defaultValue: "Reconnect File…"), #selector(reconnectFile)))
            } else {
                if !menu.items.isEmpty { menu.addItem(.separator()) }
                appendShareAction(to: menu)
                appendFileActions(to: menu, general: general)
                appendZIPAction(to: general)
            }

            if stack != nil {
                general.addItem(actionItem(String(localized: "shelf.stack.split", defaultValue: "Split Stack"), #selector(splitStack)))
            } else {
                let lockTitle = item.isLocked ? String(localized: "shelf.action.unlock", defaultValue: "Unlock Item")
                                              : String(localized: "shelf.action.lock", defaultValue: "Lock Item")
                general.addItem(actionItem(lockTitle, #selector(toggleLock), symbol: item.isLocked ? "lock.open" : "lock"))
                general.addItem(actionItem(String(localized: "shelf.action.remove", defaultValue: "Remove"), #selector(remove)))
                appendSelectionActions(to: general, clickedID: item.id)
            }
            if stack == nil, case .text(let text) = item.content, let color = ShelfColor(text) {
                let submenu = NSMenu(title: String(localized: "color.copy", defaultValue: "Copy Color"))
                for (label, value) in color.representations {
                    let entry = actionItem("\(label) · \(value)", #selector(copyColor(_:)))
                    entry.representedObject = value
                    submenu.addItem(entry)
                }
                let colors = NSMenuItem(title: String(localized: "color.copy", defaultValue: "Copy Color"), action: nil, keyEquivalent: "")
                colors.submenu = submenu
                colors.image = NSImage(systemSymbolName: "eyedropper", accessibilityDescription: nil)
                general.addItem(colors)
            }
            if stack == nil, case .file(let file) = item.content {
                if [.imported, .archive].contains(PlupoTemporaryFiles.kind(of: file)) {
                    appendTemporaryFileActions(to: general)
                }
                let rename = actionItem(String(localized: "files.rename.action", defaultValue: "Rename…"), #selector(renameFile))
                general.insertItem(rename, at: 0)
            }
            let images = NSMenu()
            let pdf = NSMenu()
            let extensions = NSMenu()
            appendImageActions(to: images)
            if !needsReconnect {
                appendUserActions(to: menu, images: images, pdf: pdf, extensions: extensions)
            }
            let actions = NSMenu(title: String(localized: "shelf.menu.actions", defaultValue: "Actions"))
            addSection(String(localized: "images.actions", defaultValue: "Image Actions"), items: images, to: actions)
            addSection(String(localized: "shelf.menu.pdf", defaultValue: "PDF Actions"), items: pdf, to: actions)
            addSection(String(localized: "actions.run.title", defaultValue: "Extensions"), items: extensions, to: actions)
            addSection(String(localized: "shelf.menu.general", defaultValue: "General Actions"), items: general, to: actions)
            let entry = NSMenuItem(title: actions.title, action: nil, keyEquivalent: "")
            entry.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: nil)
            entry.submenu = actions
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            menu.addItem(entry)
            showMenuImages(in: menu)
            return menu
        }

        private func showMenuImages(in menu: NSMenu) {
            for entry in menu.items {
                if entry.image != nil { entry.preferVisibleImage() }
                if let submenu = entry.submenu { showMenuImages(in: submenu) }
            }
        }

        @objc private func copyColor(_ sender: NSMenuItem) {
            guard let value = sender.representedObject as? String else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(value, forType: .string)
        }

        private func appendTemporaryFileActions(to menu: NSMenu) {
            menu.addItem(.separator())
            for (title, action) in [(String(localized: "files.saveAs", defaultValue: "Save As…"), #selector(saveTemporaryFileAs)),
                                    (String(localized: "files.keep", defaultValue: "Keep Between Launches"), #selector(keepTemporaryFile))] {
                if action == #selector(keepTemporaryFile) && !WindowManager.shared.savedShelf.isEnabled { continue }
                let entry = actionItem(title, action)
                entry.toolTip = String(localized: "files.temporary.help", defaultValue: "Save a permanent copy before removing this temporary file from the shelf.")
                menu.addItem(entry)
            }
        }

        @objc private func saveTemporaryFileAs() {
            guard let item, let source = try? item.exportSource?.prepare() else { return }
            let access = ScopedFileAccess([source])
            let panel = NSSavePanel()
            panel.nameFieldStringValue = source.lastPathComponent
            guard panel.runModal() == .OK, let target = panel.url else { return }
            Task {
                defer { withExtendedLifetime(access) {} }
                do {
                    try await Task.detached(priority: .userInitiated) {
                        try PlupoTemporaryFiles.validateDestination(target, for: source)
                        try FileManager.default.copyItem(at: source, to: target)
                    }.value
                    viewModel?.useSavedCopy(item.id, at: target)
                } catch { NSAlert(error: error).runModal() }
            }
        }

        @objc private func keepTemporaryFile() {
            guard let item, let source = try? item.exportSource?.prepare(), WindowManager.shared.savedShelf.isEnabled else { return }
            let access = ScopedFileAccess([source])
            Task {
                defer { withExtendedLifetime(access) {} }
                do {
                    let target = try await Task.detached(priority: .userInitiated) {
                        try PlupoTemporaryFiles.keepFile(source)
                    }.value
                    viewModel?.useSavedCopy(item.id, at: target)
                } catch { NSAlert(error: error).runModal() }
            }
        }

        @objc private func reconnectFile() {
            if let id = item?.id { viewModel?.onReconnectFile?(id) }
        }

        @objc private func renameFile() {
            guard let item, case .file(let file) = item.content else { return }
            let alert = NSAlert()
            alert.messageText = String(localized: "files.rename.title", defaultValue: "Rename File")
            let field = NSTextField(string: file.lastPathComponent)
            field.frame.size.width = 280
            alert.accessoryView = field
            alert.window.initialFirstResponder = field
            alert.addButton(withTitle: String(localized: "files.rename.confirm", defaultValue: "Rename"))
            alert.addButton(withTitle: String(localized: "common.cancel", defaultValue: "Cancel"))
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            do {
                func renameWithCurrentAccess() throws -> URL? {
                    guard let result = try viewModel?.renameFile(item.id, to: field.stringValue) else { return nil }
                    WindowManager.shared.savedShelf.retainReadAccess(to: [result])
                    return result
                }
                let renamed: URL?
                do {
                    renamed = try renameWithCurrentAccess()
                } catch let error as CocoaError where error.code == .fileWriteNoPermission || error.code == .fileReadNoPermission {
                    let parent = file.deletingLastPathComponent()
                    guard let folder = authorizeFolder(parent, title: String(localized: "files.authorize.source", defaultValue: "Allow Access to the File’s Folder")) else { return }
                    let accessing = folder.startAccessingSecurityScopedResource()
                    defer { if accessing { folder.stopAccessingSecurityScopedResource() } }
                    renamed = try renameWithCurrentAccess()
                }
                if let renamed {
                    for monitor in FolderMonitors.shared.monitors + [ScreenshotMonitor.shared] {
                        monitor.ignoreRename(to: renamed)
                    }
                }
            } catch {
                let failure = NSAlert()
                failure.messageText = String(localized: "files.rename.error", defaultValue: "Could not rename the file")
                failure.informativeText = error.localizedDescription
                failure.runModal()
            }
        }

        private func appendShareAction(to menu: NSMenu) {
            let entry = actionItem(String(localized: "shelf.share", defaultValue: "Share…"), #selector(shareItems))
            menu.addItem(entry)
        }

        @objc private func shareItems() {
            guard window != nil else { return }
            let selection = contextItems
            var missing: [ShelfItem] = []
            let payload: [Any] = selection.compactMap { item -> Any? in
                if case .text(let text) = item.content { return text }
                if case .link(let link, _) = item.content, !ShelfItem.isWebLink(link) { return link.absoluteString }
                guard let url = item.exportURL else { missing.append(item); return nil }
                return url
            }
            if !missing.isEmpty { viewModel?.reportIncompleteExport(missing, total: selection.count); return }
            guard !payload.isEmpty else { return }
            let picker = NSSharingServicePicker(items: payload)
            shareAccess = ScopedFileAccess(payload.compactMap { ($0 as? URL).flatMap { $0.isFileURL ? $0 : nil } })
            picker.delegate = self
            sharingPicker = picker
            picker.show(relativeTo: bounds, of: self, preferredEdge: .minY)
        }

        func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker,
                                  delegateFor sharingService: NSSharingService) -> (any NSSharingServiceDelegate)? {
            self
        }

        func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, didChoose service: NSSharingService?) {
            if service == nil { shareAccess = nil }
        }

        func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
            shareAccess = nil
        }

        func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: any Error) {
            shareAccess = nil
        }

        private func appendSelectionActions(to menu: NSMenu, clickedID: UUID) {
            guard let viewModel, viewModel.selectedIDs.contains(clickedID), viewModel.selectedIDs.count > 1 else { return }
            let selected = viewModel.itemsForDrag(startingAt: clickedID)
            menu.addItem(.separator())
            let actions: [(String, Selector, Bool)] = [
                (String(localized: "shelf.selection.lock", defaultValue: "Lock Selected"), #selector(lockSelected), selected.contains { !$0.isLocked }),
                (String(localized: "shelf.selection.unlock", defaultValue: "Unlock Selected"), #selector(unlockSelected), selected.contains { $0.isLocked }),
                (String(localized: "shelf.selection.remove", defaultValue: "Remove Selected"), #selector(removeSelected), true)
            ]
            for (title, action, available) in actions where available {
                let entry = actionItem(title, action)
                menu.addItem(entry)
            }
        }

        @objc private func lockSelected() { viewModel?.setSelectionLocked(true) }
        @objc private func unlockSelected() { viewModel?.setSelectionLocked(false) }
        @objc private func removeSelected() { viewModel?.removeSelection() }

        private func appendOpenWith(to menu: NSMenu, file: URL) {
            let workspace = NSWorkspace.shared
            let defaultApp = workspace.urlForApplication(toOpen: file)
            func displayName(_ app: URL) -> String {
                let name = FileManager.default.displayName(atPath: app.path)
                return name.lowercased().hasSuffix(".app") ? String(name.dropLast(4)) : name
            }
            let alternatives = workspace.urlsForApplications(toOpen: file).map { url in
                (url: url, name: displayName(url))
            }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            let apps = (defaultApp.map { [(url: $0, name: displayName($0))] } ?? []) + alternatives
            guard !apps.isEmpty else { return }

            let submenu = NSMenu(title: String(localized: "files.openWith.title", defaultValue: "Open With"))
            var seen = Set<URL>()
            for (app, name) in apps where seen.insert(app.standardizedFileURL).inserted {
                let title = app == defaultApp ? String(localized: "files.openWith.default", defaultValue: "\(name) (Default)") : name
                let entry = actionItem(title, #selector(openWith(_:)))
                entry.representedObject = app
                entry.toolTip = app.path
                let icon = workspace.icon(forFile: app.path)
                icon.size = NSSize(width: 16, height: 16)
                entry.image = icon
                submenu.addItem(entry)
            }
            let entry = NSMenuItem(title: String(localized: "files.openWith.title", defaultValue: "Open With"), action: nil, keyEquivalent: "")
            entry.submenu = submenu
            if let defaultApp {
                let icon = workspace.icon(forFile: defaultApp.path)
                icon.size = NSSize(width: 16, height: 16)
                entry.image = icon
            } else {
                entry.image = NSImage(systemSymbolName: "arrow.up.forward.app", accessibilityDescription: nil)
            }
            menu.addItem(entry)
        }

        @objc private func openWith(_ sender: NSMenuItem) {
            guard let item, case .file = item.content, let file = item.exportURL,
                  let app = sender.representedObject as? URL else { return }
            let accessing = file.startAccessingSecurityScopedResource()
            NSWorkspace.shared.open([file], withApplicationAt: app, configuration: .init()) { _, error in
                if accessing { file.stopAccessingSecurityScopedResource() }
                guard let error else { return }
                Task { @MainActor in
                    let alert = NSAlert()
                    alert.messageText = String(localized: "files.open.error", defaultValue: "Could not open \(file.lastPathComponent)")
                    alert.informativeText = error.localizedDescription
                    alert.runModal()
                }
            }
        }

        private var contextItems: [ShelfItem] {
            guard let item, let viewModel else { return [] }
            return stack.map { viewModel.stackItems($0) } ?? viewModel.itemsForDrag(startingAt: item.id)
        }

        private var fileItems: [(id: UUID, url: URL, identity: ShelfItem.FileIdentity)] {
            contextItems.compactMap {
                guard case .file(let url) = $0.content, let identity = $0.fileIdentity else { return nil }
                return ($0.id, url, identity)
            }
        }

        private var eligibleTrashItems: [(id: UUID, url: URL, identity: ShelfItem.FileIdentity)] {
            fileItems.filter { PlupoTemporaryFiles.kind(of: $0.url) == .original && !ShelfItem.isInTrash($0.url) }
        }

        @objc private func moveOriginalsToTrash() {
            let selection = eligibleTrashItems
            guard let model = viewModel, !selection.isEmpty, model.fileTransferStatus == nil else { return }
            let unique = Dictionary(grouping: selection, by: \.identity)
            let alert = NSAlert()
            alert.messageText = unique.count == 1 ? String(localized: "files.trash.confirmOne", defaultValue: "Move the original to Trash?") : String(localized: "files.trash.confirmMany", defaultValue: "Move \(unique.count) originals to Trash?")
            alert.addButton(withTitle: String(localized: "files.trash.confirm", defaultValue: "Move to Trash"))
            alert.addButton(withTitle: String(localized: "common.cancel", defaultValue: "Cancel"))
            alert.buttons[0].hasDestructiveAction = true
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            model.fileTransferStatus = String(localized: "files.trash.progress", defaultValue: "Moving originals to Trash…")
            model.fileTransferCancelled = false
            Task {
                defer { model.fileTransferStatus = nil }
                var moved: [UUID: URL] = [:]
                var failures: [String] = []
                for group in unique.values {
                    guard !model.fileTransferCancelled, let file = group.first else { break }
                    do {
                        let target: URL
                        do {
                            target = try await trashFile(file.url, identity: file.identity)
                        } catch let error as CocoaError where error.code == .fileWriteNoPermission || error.code == .fileReadNoPermission {
                            guard let folder = authorizeFolder(file.url.deletingLastPathComponent(),
                                                               title: String(localized: "files.authorize.source", defaultValue: "Allow Access to the File’s Folder")) else { throw error }
                            let scoped = folder.startAccessingSecurityScopedResource()
                            defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
                            target = try await trashFile(file.url, identity: file.identity)
                        }
                        for card in group { moved[card.id] = target }
                    } catch {
                        failures.append(file.url.lastPathComponent)
                    }
                }
                if !moved.isEmpty {
                    model.finishFileMove(destinations: moved, keepItems: true)
                    WindowManager.shared.savedShelf.retainReadAccess(to: Set(moved.values))
                }
                if !failures.isEmpty { model.reportDropError(String(localized: "files.trash.error", defaultValue: "Could not move to Trash: \(failures.joined(separator: ", "))")) }
            }
        }

        private func trashFile(_ url: URL, identity: ShelfItem.FileIdentity) async throws -> URL {
            try await Task.detached(priority: .userInitiated) {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard ShelfItem.FileIdentity(url) == identity else { throw CocoaError(.fileReadNoSuchFile) }
                var target: NSURL?
                try FileManager.default.trashItem(at: url, resultingItemURL: &target)
                guard let target else { throw CocoaError(.fileNoSuchFile) }
                return target as URL
            }.value
        }

        private func appendFileActions(to menu: NSMenu, general: NSMenu) {
            guard !fileItems.isEmpty else { return }
            menu.addItem(.separator())
            general.addItem(actionItem(String(localized: "files.copyPath", defaultValue: "Copy Path"), #selector(copyPaths)))
            if !eligibleTrashItems.isEmpty {
                general.addItem(actionItem(String(localized: "files.trash.action", defaultValue: "Move Originals to Trash…"), #selector(moveOriginalsToTrash)))
            }
            let recentFolders = RecentFileDestinations.folders()
            for (title, move) in [(String(localized: "files.copyTo", defaultValue: "Copy to"), false), (String(localized: "files.moveTo", defaultValue: "Move to"), true)] {
                let submenu = NSMenu(title: title)
                for url in recentFolders {
                    let entry = NSMenuItem(title: url.lastPathComponent, action: #selector(transferFiles(_:)), keyEquivalent: "")
                    entry.toolTip = url.path
                    entry.target = self
                    entry.representedObject = url
                    entry.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
                    entry.tag = move ? 1 : 0
                    submenu.addItem(entry)
                }
                if !submenu.items.isEmpty { submenu.addItem(.separator()) }
                let choose = actionItem(String(localized: "monitoring.chooseFolder", defaultValue: "Choose Folder…"), #selector(transferFiles(_:)))
                choose.tag = move ? 1 : 0
                submenu.addItem(choose)
                let entry = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                entry.image = NSImage(systemSymbolName: move ? "arrow.right.circle" : "plus.square.on.square",
                                      accessibilityDescription: nil)
                entry.submenu = submenu
                menu.addItem(entry)
            }
        }

        private func appendUserActions(to menu: NSMenu, images: NSMenu, pdf: NSMenu, extensions: NSMenu) {
            let selection = contextItems
            guard !selection.isEmpty else { return }
            let quick = PreferencesStore.shared.showQuickActions
            for action in QuickAction.available() where action.accepts(selection) {
                func add(to target: NSMenu) {
                    let entry = actionItem(action.title, #selector(runUserAction(_:)), symbol: action.symbol)
                    entry.representedObject = action.id
                    if case .plugin(let plugin) = action { entry.toolTip = plugin.detail }
                    target.addItem(entry)
                }
                switch action {
                case .plugin(let plugin):
                    if plugin.isPinned { add(to: menu) }
                    guard quick || !plugin.isPinned else { continue }
                    if plugin.settings.filter == .pdf || plugin.selection.types == [.pdf] {
                        add(to: pdf)
                    } else if plugin.settings.filter == .images || plugin.selection.types == [.image] {
                        add(to: images)
                    } else {
                        add(to: extensions)
                    }
                default:
                    break
                }
            }
            extensions.addItem(actionItem(String(localized: "actions.folder.open", defaultValue: "Open Scripts Folder…"), #selector(openUserActionsFolder)))
        }

        @objc private func openUserActionsFolder() {
            do {
                try ShelfUserAction.openDirectory()
            } catch {
                guard let directory = ShelfUserAction.directory else { return }
                let alert = NSAlert()
                alert.messageText = String(localized: "actions.folder.title", defaultValue: "Open the Scripts Folder in Finder")
                alert.informativeText = String(localized: "actions.folder.instructions", defaultValue: "Create this folder in Finder, then put your actions inside it.\n\n\(directory.path)")
                alert.runModal()
            }
        }

        @objc private func runUserAction(_ sender: NSMenuItem) {
            guard let id = sender.representedObject as? String, let model = viewModel,
                  let action = QuickAction.available().first(where: { $0.id == id }) else { return }
            let selection = contextItems
            let sources = selection.compactMap(\.exportSource)
            guard !sources.isEmpty, sources.count == selection.count else {
                model.reportIncompleteExport(selection.filter { $0.exportSource == nil }, total: selection.count)
                return
            }
            model.operations.submit(action.job(holding: selection) { selection })
        }

        private enum ImageCommand: Int, CaseIterable {
            case resize, convert, compress, stripMetadata, stitch, pdf

            var title: String {
                switch self {
                case .resize: String(localized: "images.resize.action", defaultValue: "Resize…")
                case .convert: String(localized: "images.convert.action", defaultValue: "Convert Format…")
                case .compress: String(localized: "images.compress.action", defaultValue: "Compress as JPEG…")
                case .stripMetadata: String(localized: "images.metadata.remove", defaultValue: "Remove Metadata")
                case .stitch: String(localized: "images.combine.action", defaultValue: "Combine Images…")
                case .pdf: String(localized: "images.pdf.create", defaultValue: "Create PDF")
                }
            }

            func configuration() -> ShelfImageAction? {
                switch self {
                case .stripMetadata: return .stripMetadata
                case .pdf: return .pdf
                case .resize, .compress:
                    let resize = self == .resize
                    let alert = dialog(resize ? String(localized: "images.resize.title", defaultValue: "Resize Images") : String(localized: "images.compress.title", defaultValue: "Compress Images"))
                    alert.informativeText = resize
                        ? String(localized: "images.resize.prompt", defaultValue: "Enter the maximum length of the longest side in pixels (1–16384). Images keep their proportions.")
                        : String(localized: "images.compress.prompt", defaultValue: "Enter JPEG quality from 1 to 100. Lower values favor smaller files. Transparent areas become white.")
                    let field = NSTextField(string: resize ? "1600" : "70")
                    field.frame = NSRect(x: 0, y: 0, width: 120, height: 24)
                    alert.accessoryView = field
                    alert.window.initialFirstResponder = field
                    while alert.runModal() == .alertFirstButtonReturn {
                        if let value = Int(field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)),
                           (1...(resize ? 16_384 : 100)).contains(value) {
                            return resize ? .resize(value) : .compress(Double(value) / 100)
                        }
                        NSSound.beep()
                    }
                    return nil
                case .convert, .stitch:
                    let convert = self == .convert
                    let formats = ShelfImageAction.Format.writable
                    guard !convert || !formats.isEmpty else { return nil }
                    let alert = dialog(convert ? String(localized: "images.convert.title", defaultValue: "Convert Images") : String(localized: "images.combine.title", defaultValue: "Combine Images"))
                    alert.informativeText = convert ? String(localized: "images.convert.prompt", defaultValue: "Choose an output format.") : String(localized: "images.combine.prompt", defaultValue: "Choose how to arrange images in shelf order.")
                    let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 220, height: 28))
                    picker.addItems(withTitles: convert ? formats.map(\.rawValue) : [String(localized: "images.combine.vertical", defaultValue: "Top to Bottom"), String(localized: "images.combine.horizontal", defaultValue: "Left to Right")])
                    alert.accessoryView = picker
                    guard alert.runModal() == .alertFirstButtonReturn else { return nil }
                    let index = picker.indexOfSelectedItem
                    if convert {
                        guard formats.indices.contains(index) else { return nil }
                        return .convert(formats[index])
                    }
                    return .stitch(horizontal: index == 1)
                }
            }

            private func dialog(_ title: String) -> NSAlert {
                let alert = NSAlert()
                alert.messageText = title
                alert.addButton(withTitle: String(localized: "images.createCopy", defaultValue: "Create Copy"))
                alert.addButton(withTitle: String(localized: "common.cancel", defaultValue: "Cancel"))
                return alert
            }
        }

        private func appendImageActions(to menu: NSMenu) {
            let selection = contextItems
            guard !selection.isEmpty, selection.allSatisfy(ShelfImageAction.supports) else { return }
            for command in ImageCommand.allCases where command != .stitch || selection.count > 1 {
                let symbol: String = switch command {
                case .resize: "arrow.up.left.and.arrow.down.right"
                case .convert: "arrow.triangle.2.circlepath"
                case .compress: "arrow.down.right.and.arrow.up.left"
                case .stripMetadata: "tag.slash"
                case .stitch: "rectangle.split.2x1"
                case .pdf: "doc.richtext"
                }
                let entry = actionItem(command.title, #selector(runImageAction(_:)), symbol: symbol)
                entry.tag = command.rawValue
                menu.addItem(entry)
            }
        }

        @objc private func runImageAction(_ sender: NSMenuItem) {
            let selection = contextItems
            guard let model = viewModel, !selection.isEmpty, selection.allSatisfy(ShelfImageAction.supports),
                  let command = ImageCommand(rawValue: sender.tag), let action = command.configuration() else { return }
            model.operations.submit(.init(inputs: .init(selection), title: command.title, symbol: "photo") { [weak model] context in
                let result = try await context.worker { try action.run(selection, context: context) }
                try Task.checkCancellation()
                let cards = result.files.map { ShelfItem(content: .file($0)) }
                if !result.errors.isEmpty {
                    if !cards.isEmpty { model?.addItems(cards) }
                    throw ShelfImageAction.Failure(result.errors.prefix(3).joined(separator: "\n"))
                }
                return cards
            })
        }

        private func appendZIPAction(to menu: NSMenu) {
            guard !contextItems.isEmpty else { return }
            let zip = actionItem(String(localized: "archive.create", defaultValue: "Create ZIP"), #selector(createZIP))
            menu.addItem(zip)
        }

        @objc private func createZIP() {
            let items = contextItems
            guard !items.isEmpty else { return }
            viewModel?.operations.submit(QuickAction.zip.job(holding: items) { items })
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

        private func authorizeFolder(_ expected: URL, title: String) -> URL? {
            let picker = NSOpenPanel()
            picker.title = title
            picker.message = String(localized: "files.authorize.prompt", defaultValue: "Select the folder to grant access for this operation.")
            picker.directoryURL = expected
            picker.canChooseFiles = false
            picker.canChooseDirectories = true
            guard picker.runModal() == .OK, let folder = picker.url,
                  PlupoTemporaryFiles.canonicalPath(folder) == PlupoTemporaryFiles.canonicalPath(expected) else { return nil }
            return folder
        }

        @objc private func transferFiles(_ sender: NSMenuItem) {
            let files = fileItems
            guard !files.isEmpty else { return }
            let access = ScopedFileAccess(files.map(\.url))
            var destination: URL
            let recentFolder = sender.representedObject as? URL
            if let recent = recentFolder {
                destination = recent
            } else {
                let picker = NSOpenPanel()
                picker.canChooseFiles = false
                picker.canChooseDirectories = true
                picker.canCreateDirectories = true
                picker.prompt = sender.tag == 1 ? String(localized: "common.move", defaultValue: "Move") : String(localized: "common.copy", defaultValue: "Copy")
                guard picker.runModal() == .OK, let selected = picker.url else { return }
                destination = selected
            }

            guard let model = viewModel, model.fileTransferStatus == nil else { return }
            let move = sender.tag == 1
            model.fileTransferCancelled = false
            model.fileTransferStatus = move ? String(localized: "files.move.preparing", defaultValue: "Preparing move…") : String(localized: "files.copy.preparing", defaultValue: "Preparing copy…")
            Task {
                defer { model.fileTransferStatus = nil; withExtendedLifetime(access) {} }
                var scopedFolders: [URL] = []
                if destination.startAccessingSecurityScopedResource() { scopedFolders.append(destination) }
                defer { scopedFolders.forEach { $0.stopAccessingSecurityScopedResource() } }
                var moved: [UUID: URL] = [:]
                var transferred = false
                var errors: [String] = []
                var attempted = Set<ShelfItem.FileIdentity>()
                var requestedFolders = Set<String>()
                let aliases = Dictionary(grouping: files, by: \.identity)
                for file in files {
                    guard !model.fileTransferCancelled else { break }
                    guard attempted.insert(file.identity).inserted else { continue }
                    model.fileTransferStatus = move
                        ? String(localized: "files.move.progress", defaultValue: "Moving \(attempted.count) of \(aliases.count) · \(file.url.lastPathComponent)")
                        : String(localized: "files.copy.progress", defaultValue: "Copying \(attempted.count) of \(aliases.count) · \(file.url.lastPathComponent)")
                    let accessingSource = file.url.startAccessingSecurityScopedResource()
                    defer { if accessingSource { file.url.stopAccessingSecurityScopedResource() } }

                    let transfer = ShelfFileTransfer(source: file.url, identity: file.identity,
                                                     operation: move ? .move : .copy)
                    func performTransfer() async throws -> URL {
                        let folder = destination
                        return try await Task.detached(priority: .userInitiated) {
                            try transfer.perform(to: folder)
                        }.value
                    }

                    do {
                        let target: URL
                        do {
                            target = try await performTransfer()
                        } catch let error as CocoaError where error.code == .fileWriteNoPermission || error.code == .fileReadNoPermission {
                            let folder = recentFolder != nil && !FileManager.default.isWritableFile(atPath: destination.path)
                                ? destination : file.url.deletingLastPathComponent()
                            guard requestedFolders.insert(PlupoTemporaryFiles.canonicalPath(folder)).inserted,
                                  let authorized = authorizeFolder(folder, title: String(localized: "files.authorize.destination", defaultValue: "Allow Access to the Transfer Folder")) else { throw error }
                            guard !model.fileTransferCancelled else { break }
                            if authorized.startAccessingSecurityScopedResource() { scopedFolders.append(authorized) }
                            if folder.path == destination.path { destination = authorized }
                            target = try await performTransfer()
                        }
                        if move {
                            for card in aliases[file.identity, default: []] { moved[card.id] = target }
                        }
                        transferred = true
                    } catch {
                        errors.append("\(file.url.lastPathComponent): \(error.localizedDescription)")
                    }
                }
                if !moved.isEmpty {
                    model.finishFileMove(destinations: moved,
                                              keepItems: PreferencesStore.shared.keepItemsAfterDrag)
                    WindowManager.shared.savedShelf.retainReadAccess(to: Set(moved.values))
                }
                if transferred { RecentFileDestinations.remember(destination) }
                if !errors.isEmpty {
                    let alert = NSAlert()
                    alert.messageText = move ? String(localized: "files.move.partialFailure", defaultValue: "Some files couldn’t be moved") : String(localized: "files.copy.partialFailure", defaultValue: "Some files couldn’t be copied")
                    alert.informativeText = errors.joined(separator: "\n")
                    alert.runModal()
                }
            }
        }

        @objc private func splitStack() { if let stack { viewModel?.splitStack(stack.id) } }
        @objc private func toggleLock() { if let item { viewModel?.toggleLock(for: item) } }
        @objc private func showPreview() { preview?() }
        @objc private func remove() { if let item { viewModel?.removeItem(item) } }
    }
}


enum RecentFileDestinations {
    private static let key = "recentFileDestinations"

    static func folders() -> [URL] {
        let defaults = UserDefaults.standard
        let bookmarks = defaults.array(forKey: key) as? [Data] ?? []
        var updated = bookmarks
        let folders = bookmarks.enumerated().compactMap { index, bookmark -> URL? in
            guard let resolved = try? FileBookmarkAccess.readWrite.resolve(bookmark) else { return nil }
            let url = resolved.url
            if resolved.isStale, url.startAccessingSecurityScopedResource() {
                defer { url.stopAccessingSecurityScopedResource() }
                if let refreshed = try? FileBookmarkAccess.readWrite.bookmark(for: url) { updated[index] = refreshed }
            }
            return url
        }
        if updated != bookmarks { defaults.set(updated, forKey: key) }
        return folders
    }

    static func remember(_ folder: URL) {
        guard let bookmark = try? FileBookmarkAccess.readWrite.bookmark(for: folder) else { return }
        let defaults = UserDefaults.standard
        let previous = (defaults.array(forKey: key) as? [Data] ?? []).filter {
            (try? FileBookmarkAccess.readWrite.resolve($0).url.standardizedFileURL) != folder.standardizedFileURL
        }
        defaults.set(Array(([bookmark] + previous).prefix(5)), forKey: key)
    }

    static func forget() {
        UserDefaults.standard.removeObject(forKey: key)
    }

}
