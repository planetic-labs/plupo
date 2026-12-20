import AppKit

@main
struct WindowRegressionTests {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let suite = "Plupo.WindowRegression.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = PreferencesStore(defaults: defaults)
        preferences.showOnDragStart = true
        preferences.showPointerOnDragStart = false
        preferences.showBehavior = .shortcut
        let manager = WindowManager(preferences: preferences)
        var checks = 0
        func expect(_ value: @autoclosure () -> Bool, _ message: String) {
            checks += 1
            guard value() else { fatalError(message) }
        }
        do {
            let menu = NSMenu()
            let anchor = NSMenuItem.separator()
            menu.addItem(anchor)
            let section = ShelfStatusMenu()
            section.anchor = anchor
            let shelf = ShelfViewModel()
            let files = (1...4).map { ShelfItem(content: .file(URL(fileURLWithPath: "/tmp/example-\($0).txt"))) }
            section.update(menu, items: [files[0]], availableBytes: nil)
            expect(menu.items.compactMap(\.submenu).first?.items.count == 3, "All Files for one file includes a separator and Clear All")
            expect(menu.items.first(where: { $0.representedObject != nil })?.image != nil, "Menu entries include file icons")
            section.update(menu, items: files, availableBytes: nil)
            expect(menu.items.compactMap { ($0.representedObject as? [UUID])?.first } == Array(files.reversed().prefix(3).map(\.id)), "Show three latest files")
            shelf.addItems(files, asStack: true)
            section.update(menu, items: shelf.items, availableBytes: 1)
            expect(menu.items.first?.isSeparatorItem == true && menu.items[1].image != nil, "Low space shows a warning")
            let submenus = menu.items.compactMap(\.submenu)
            expect(submenus.count == 1 && submenus.first?.items.count == 3, "All Files includes one stack and Clear All")
            let ids = submenus[0].items[0].representedObject as? [UUID] ?? []
            expect(ids.count == 4 && submenus[0].items[0].action != nil, "A click restores the whole stack")
            expect(submenus[0].items.last?.action != nil && submenus[0].items[1].isSeparatorItem, "Clear All ends the history menu")
            shelf.clearAll()
            section.update(menu, items: shelf.fileHistory, availableBytes: nil)
            expect(menu.items.contains { ($0.representedObject as? [UUID]) == ids }, "Keep removed groups visible")
            shelf.restoreHistory(Set(ids))
            expect(shelf.selectedIDs == Set(ids) && shelf.stacks.count == 1 && shelf.items.count == 4, "Restore a stack")
            shelf.clearFileHistory()
            expect(shelf.fileHistory.isEmpty && shelf.items.count == 4, "Clear history without changing the shelf")
            section.update(menu, items: [], availableBytes: 2_000_000_000)
            expect(menu.items == [anchor], "Remove obsolete sections and extra separators")
            let clipboard = NSMenuItem(title: "Clipboard History", action: nil, keyEquivalent: "")
            section.clipboardHistoryItem = { clipboard }
            section.update(menu, items: files, availableBytes: nil)
            expect(menu.items.dropLast().last === clipboard && menu.items[menu.index(of: clipboard) - 1].submenu != nil,
                   "Clipboard History follows All Files")
            section.update(menu, items: [], availableBytes: nil)
            expect(menu.items.count == 3 && menu.items[1] === clipboard, "Clipboard History works without Recent Files")
            section.clipboardHistoryItem = { nil }
            section.update(menu, items: [], availableBytes: nil)
            expect(menu.items == [anchor], "Clearing clipboard history hides its menu item and separator")
        }
        func settle() async throws { try await Task.sleep(for: .milliseconds(800)) }
        func waitForWindow(_ condition: () -> Bool) async throws {
            let clock = ContinuousClock()
            let deadline = clock.now + .seconds(2)
            while !condition() && clock.now < deadline { try await clock.sleep(for: .milliseconds(10)) }
        }
        let parameter = try JSONDecoder().decode(ExtensionSettings.Field.self, from: Data(
            #"{"key":"width","type":"number","label":"Width","default":120}"#.utf8))
        let promptTitle = UUID().uuidString
        let request = Task { try await ExtensionParameterPrompt.request(title: promptTitle, fields: [parameter]) }
        try await waitForWindow { NSApp.windows.contains { $0.title == promptTitle && $0.isVisible } }
        expect(NSApp.windows.contains { $0.title == promptTitle && $0.isVisible }, "Parameter panel appeared")
        request.cancel()
        do { _ = try await request.value; fatalError("Cancelled parameters returned") }
        catch is CancellationError {}
        expect(!NSApp.windows.contains { $0.title == promptTitle && $0.isVisible }, "Cancel closes parameter panel")
        manager.showShelfWindow()
        manager.hideShelfWindow() // Deliberately request hiding during the opening animation.
        try await settle()
        let panel = NSApp.windows.compactMap { $0 as? NSPanel }.first!
        expect(panel.alphaValue == 0, "Hide during show animation must eventually hide")
        manager.showShelfWindow()
        manager.hideShelfWindow()
        manager.showShelfWindow()
        try await settle()
        expect(panel.alphaValue == 1, "The last request must win after rapid toggles")
        manager.hideShelfWindow()
        preferences.showBehavior = .always
        try await settle()
        expect(panel.alphaValue == 1, "Always Visible must apply to a hidden shelf immediately")
        expect(panel.frame.width == 150, "An empty shelf must open at its standard width")
        expect(manager.shelfViewModel.handleDroppedProviders([NSItemProvider(object: "width test" as NSString)]),
               "The shelf must accept the test drop")
        try await waitForWindow { manager.shelfViewModel.items.count == 1 }
        expect(manager.shelfViewModel.items.count == 1 && panel.frame.width == 150,
               "Adding the first item must keep the standard width")
        manager.minimizeShelf()
        try await settle()
        expect(panel.frame.width == 22 && panel.alphaValue == 1 && manager.shelfViewModel.items.count == 1,
               "Minimizing a populated shelf must show a handle and preserve the cards")
        manager.expandShelf()
        try await settle()
        expect(panel.frame.width == 150 && panel.alphaValue == 1, "Expanding the handle must reopen the shelf")
        manager.shelfViewModel.clearAll()
        try await settle()
        expect(manager.shelfViewModel.items.isEmpty && panel.frame.width == 150,
               "Removing the last item must keep the standard width")
        preferences.showBehavior = .dragStarts
        manager.showShelfWindow()
        manager.dragDidEnd() // Schedule hiding an empty shelf.
        preferences.showBehavior = .always
        try await settle()
        expect(panel.alphaValue == 1, "An old hide timer must not override Always Visible")
        preferences.showBehavior = .dragStarts
        manager.showShelfWindow()
        manager.dragDidEnd()
        manager.dragDidBegin(source: .monitor)
        try await settle()
        expect(panel.alphaValue == 1, "A new drag must cancel the old hide timer")
        manager.dragDidEnd(source: .monitor)
        try await settle()
        expect(panel.alphaValue == 0, "An empty shelf should hide when the final drag ends")

        expect(!preferences.showQuickActions, "Quick Actions must be opt-in")
        preferences.showQuickActions = true
        expect(PreferencesStore(defaults: defaults).showQuickActions, "Remember the Quick Actions preference")
        let screen = CGRect(x: -800, y: 0, width: 800, height: 600)
        for y in [0, 300, 516] {
            let square = CGRect(x: -84, y: y, width: 84, height: 84)
            for count in [0, 3, 21] {
                let (frame, above) = QuickActionPanel.frame(anchor: square, screen: screen, count: count)
                expect(screen.contains(frame) && !square.intersects(frame) && above == (y == 0),
                       "Keep actions on-screen without moving the original target")
            }
        }
        let direct = ShelfViewModel()
        let input = NSItemProvider(object: "input" as NSString)
        expect(direct.enqueueDrop([input], action: .zip), "Accept a direct action drop")
        try await waitForWindow { direct.operations.cards.isEmpty }
        expect(direct.items.map(\.title) == ["Archive.zip"], "Only the ZIP output reaches the shelf")
        expect(!direct.enqueueDrop([input, NSItemProvider()], action: .zip), "Never run an incomplete action batch")
        expect(direct.dropError != nil && direct.items.count == 1, "Report incomplete inputs without running actions")
        expect(direct.enqueueDrop([input], action: .pdf), "Report incompatible input on the operation card")
        try await waitForWindow { direct.operations.cards.contains { if case .failed = $0.phase { return true }; return false } }
        expect(direct.items.count == 1, "A failed action leaves previous results intact")
        preferences.showQuickActions = false
        let model = ShelfViewModel()
        let item = ShelfItem(content: .text("menu test"))
        // The native context menu uses one toggle action for both labels.
        let view = NativeDragSource.DragView()
        view.item = item
        view.viewModel = model
        let event = NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                                      windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        expect(view.menu(for: event)?.items.last?.submenu?.items.contains(where: { $0.title == "Lock Item" && $0.image != nil }) == true, "Unlocked menu label must offer locking")
        var locked = item
        locked.isLocked = true
        view.item = locked
        let menu = view.menu(for: event)!
        expect(menu.items.first?.title == "Quick Look" && menu.items.first?.image != nil, "Quick Look leads the text card menu")
        let actions = menu.items.last?.submenu
        expect(actions?.items.contains(where: { $0.isSectionHeader && $0.title == "General Actions" }) == true, "General actions have their own section")
        let unlock = actions?.items.first(where: { $0.title == "Unlock Item" })
        expect(unlock?.action == NSSelectorFromString("toggleLock"), "Unlock must invoke the real toggle action")
        #if compiler(>=6.4)
        if #available(macOS 27, *) {
            expect(menu.items.first?.preferredImageVisibility == .visible, "Context menu requests visible icons")
            expect(unlock?.preferredImageVisibility == .visible, "Nested actions request visible icons")
        }
        #endif
        let image = ShelfItem(content: .image(Data(), name: "Test.png"))
        let imageModel = ShelfViewModel()
        imageModel.addItems([image])
        view.viewModel = imageModel
        view.item = image
        expect(view.menu(for: event)?.items.last?.submenu?.items.first?.title == "Image Actions", "Image actions lead for an image selection")
        let statusPasteboard = NSPasteboard.withUniqueName()
        defer { statusPasteboard.releaseGlobally() }
        let statusFile = FileManager.default.temporaryDirectory.appendingPathComponent("Menu Bar File.pdf")
        expect(statusPasteboard.writeObjects([statusFile as NSURL]), "The test pasteboard must accept a file URL")
        let statusProviders = ShelfImportPolicy.providers(from: statusPasteboard)
        expect(model.handleDroppedProviders(statusProviders), "The menu bar must pass files to the shared import path")
        try await settle()
        expect(model.items.map(\.title) == ["Menu Bar File.pdf"], "The menu bar import must preserve the filename")
        var shake = DragShakeGesture()
        let points: [CGFloat] = [0, 25, 0, 25, 0]
        let responses = points.enumerated().map { index, x in
            shake.sample(NSPoint(x: x, y: 0), time: Double(index) * 0.1)
        }
        expect(responses == [false, false, false, false, true], "Three quick reversals must trigger shaking")
        shake.reset()
        expect(!points.enumerated().contains { index, x in
            shake.sample(NSPoint(x: x, y: 0), time: Double(index))
        }, "Slow reversals must not trigger shaking")
        shake.reset()
        expect(!points.enumerated().contains { index, x in
            shake.sample(NSPoint(x: x, y: 0), time: Double(index) * 0.1, minimumDistance: 28)
        }, "Low sensitivity should reject small shakes")
        let simulatedScreen = NSRect(x: -1512, y: 300, width: 1512, height: 982)
        let simulatedLeft = NSRect(x: -1512, y: 1250, width: 650, height: 32)
        let simulatedRight = NSRect(x: -650, y: 1250, width: 650, height: 32)
        let notchFrame = NotchDropGeometry.frame(screen: simulatedScreen, topInset: 32,
                                                left: simulatedLeft, right: simulatedRight)
        expect(notchFrame == NSRect(x: -870, y: 1222, width: 228, height: 60),
               "Notch geometry should use the screen origin and leave a reachable strip below the housing")
        expect(NotchDropGeometry.frame(screen: simulatedScreen, topInset: 0,
                                       left: nil, right: nil) == nil,
               "A screen without a notch must not have a drop target")
        manager.showDropShelfNearPointer()
        let square = NSApp.windows.compactMap { $0 as? NSPanel }.first {
            $0 !== panel && $0.isVisible && $0.frame.size == NSSize(width: 84, height: 84)
        }
        expect(square != nil, "The cursor target must use a separate panel")
        expect(panel.alphaValue == 0, "Opening the cursor target must leave a hidden side shelf hidden")
        expect(manager.shelfViewModel.handleDroppedProviders(statusProviders), "The first drop must start importing")
        try await settle()
        expect(square?.isVisible == false && panel.isVisible && panel.frame.width == 150,
               "Completing the first drop must restore the normal shelf window")
        expect(manager.shelfViewModel.handleDroppedProviders(statusProviders), "A second drop must start importing")
        try await settle()
        expect(manager.shelfViewModel.items.count == 2, "Both drops must reach the shelf")
        let sideFrame = panel.frame
        manager.dragDidBegin(source: .monitor)
        preferences.showQuickActions = true
        manager.showDropShelfNearPointer()
        let strip = NSApp.windows.compactMap { $0 as? NSPanel }.first {
            $0.isVisible && $0.frame.size == NSSize(width: 84, height: 30)
        }
        expect(strip != nil, "Show a separate action strip when enabled")
        expect(!QuickAction.pdf.mightAccept([.string]) && QuickAction.zip.mightAccept([.string]),
               "Dim unsupported actions before importing")
        let nextSquare = NSApp.windows.compactMap { $0 as? NSPanel }.first {
            $0 !== panel && $0.isVisible && $0.frame.size == NSSize(width: 84, height: 84)
        }
        expect(nextSquare != nil && panel.isVisible && panel.alphaValue == 1 && panel.frame == sideFrame,
               "The cursor target must leave a populated side shelf visible at its original position")
        manager.dragDidEnd(source: .monitor)
        try await settle()
        expect(strip?.isVisible == false, "Close the quick action strip with the square")
        expect(nextSquare?.isVisible == false && panel.isVisible && panel.alphaValue == 1,
               "Ending the drag must dismiss the cursor target while keeping the populated side shelf visible")
        manager.shelfViewModel.clearAll()

        let screenshotFolder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: screenshotFolder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: screenshotFolder) }
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aB9sAAAAASUVORK5CYII=")!
        func markScreenshot(_ url: URL) throws {
            let tag = try PropertyListSerialization.data(fromPropertyList: true, format: .binary, options: 0)
            let result = tag.withUnsafeBytes {
                setxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", $0.baseAddress, $0.count, 0, 0)
            }
            expect(result == 0, "The test screenshot must have the macOS capture attribute")
        }
        func writeScreenshot(_ name: String) throws {
            let url = screenshotFolder.appendingPathComponent(name)
            try png.write(to: url, options: .atomic)
            try markScreenshot(url)
        }
        try writeScreenshot("Old screenshot.png")
        var imported: [ShelfItem] = []
        let monitor = ScreenshotMonitor { imported.append(contentsOf: $0) }
        defer { monitor.stop() }
        try await monitor.start(in: screenshotFolder)
        try png.write(to: screenshotFolder.appendingPathComponent("Ordinary image.png"))
        try writeScreenshot("New screenshot.png")
        try await Task.sleep(for: .milliseconds(2400))
        expect(imported.map(\.title) == ["New screenshot.png"], "Import only new screenshots, once")
        expect(monitor.detectedScreenshot, "A successful import should confirm setup")
        try writeScreenshot("New screenshot.png")
        try await Task.sleep(for: .milliseconds(1300))
        expect(imported.count == 2, "Replacing a screenshot between polls must import the new file at the same path")
        var newestScreenshot: String?
        monitor.onLatestScreenshot = { newestScreenshot = $0.title }
        try writeScreenshot("Z Older.png")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -10)],
                                               ofItemAtPath: screenshotFolder.appendingPathComponent("Z Older.png").path)
        try writeScreenshot("A Newer.png")
        try await waitForWindow { imported.count == 4 }
        expect(newestScreenshot == "A Newer.png", "Automatic copying must choose the newest capture by time, regardless of filename")
        monitor.stop()
        try writeScreenshot("While paused.png")
        try await monitor.start(in: screenshotFolder)
        try await Task.sleep(for: .milliseconds(1300))
        expect(imported.count == 4, "Resuming should skip screenshots already present")
        monitor.stop()
        defer {
            ScreenshotMonitor.shared.stop()
            ScreenshotMonitor.downloads.stop()
        }
        let exportsFolder = screenshotFolder.appendingPathComponent("Exports", isDirectory: true)
        try FileManager.default.createDirectory(at: exportsFolder, withIntermediateDirectories: false)
        let filterDefaultsID = UUID().uuidString
        let filterDefaults = UserDefaults(suiteName: filterDefaultsID)!
        defer { filterDefaults.removePersistentDomain(forName: filterDefaultsID) }
        var exports: [ShelfItem] = []
        var exportBatches = 0
        let folderShelf = ShelfViewModel()
        let old = [ShelfItem(content: .text("A")), ShelfItem(content: .text("B"))]
        folderShelf.addItems(old, asStack: true)
        let group = folderShelf.stacks[0].id
        let membersKey = "monitoredFolderBookmark.stackMembers"
        let groupKey = "monitoredFolderBookmark.groupID"
        filterDefaults.set(old.map { $0.id.uuidString }, forKey: membersKey)
        filterDefaults.set(true, forKey: "monitoredFolderBookmark.singleStack")
        let exportsMonitor = ScreenshotMonitor(defaults: filterDefaults, screenshotsOnly: false, onGroupedImport: { items, previous in
            exportBatches += 1
            exports.append(contentsOf: items)
            return folderShelf.addItemsToFolderStack(items, continuing: previous)
        }, onImport: { _ in fatalError("Expected a grouped import") })
        exportsMonitor.restore()
        exportsMonitor.migrateGroup(in: folderShelf)
        expect(filterDefaults.string(forKey: groupKey) == group.uuidString && filterDefaults.object(forKey: membersKey) == nil,
               "A legacy monitor must remember only the existing group ID")
        folderShelf.removeItem(old[0])
        exportsMonitor.extensions = ".PDF"
        try await exportsMonitor.start(in: exportsFolder)
        defer { exportsMonitor.stop() }
        let sharedManager = WindowManager.shared
        try await ScreenshotMonitor.shared.start(in: screenshotFolder)
        try await ScreenshotMonitor.downloads.start(in: screenshotFolder)
        let lateScreenshot = screenshotFolder.appendingPathComponent("Shared screenshot.png")
        try png.write(to: lateScreenshot)
        try Data([1]).write(to: screenshotFolder.appendingPathComponent("Incomplete.zip.crdownload"))
        try Data([1]).write(to: screenshotFolder.appendingPathComponent("Finished.zip"))
        try Data([1]).write(to: exportsFolder.appendingPathComponent("Report.pdf"))
        try Data([1]).write(to: exportsFolder.appendingPathComponent("Summary.pdf"))
        try Data([1]).write(to: exportsFolder.appendingPathComponent("Notes.txt"))
        try await Task.sleep(for: .milliseconds(2200))
        try markScreenshot(lateScreenshot)
        try await Task.sleep(for: .milliseconds(3500))
        expect(sharedManager.shelfViewModel.items.map(\.title).sorted() == ["Finished.zip", "Shared screenshot.png"],
               "A shared folder must import a screenshot once, include finished files and skip temporary files")
        expect(exports.map(\.title) == ["Report.pdf", "Summary.pdf"] && exportBatches == 1,
               "A second monitor must apply its filter and deliver nearby arrivals together")
        folderShelf.restoreLastRemoved()
        expect(folderShelf.stacks == [.init(id: group, members: (old + exports).map(\.id))],
               "A folder batch arriving before undo must stay with the original group")
        exportsMonitor.useSingleStack = false
        expect(filterDefaults.object(forKey: groupKey) == nil, "Turning off grouping must forget the previous stack")
        sharedManager.shelfViewModel.clearAll()
        sharedManager.hideShelfWindow()
        print("Passed \(checks) window and menu regression checks")
    }
}
