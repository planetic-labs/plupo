import AppKit

@main
struct WindowRegressionTests {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let preferences = PreferencesStore.shared
        let originalMode = preferences.showBehavior
        let originalSideDragStart = preferences.showOnDragStart
        let originalPointerDragStart = preferences.showPointerOnDragStart
        defer {
            preferences.showBehavior = originalMode
            preferences.showOnDragStart = originalSideDragStart
            preferences.showPointerOnDragStart = originalPointerDragStart
        }
        preferences.showOnDragStart = true
        preferences.showPointerOnDragStart = false
        preferences.showBehavior = .shortcut
        let manager = WindowManager.shared
        var checks = 0
        func expect(_ value: @autoclosure () -> Bool, _ message: String) {
            checks += 1
            guard value() else { fatalError(message) }
        }
        func settle() async throws { try await Task.sleep(for: .milliseconds(800)) }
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
        expect(panel.frame.width == 64, "An empty shelf must open at its compact width")
        expect(manager.shelfViewModel.handleDroppedProviders([NSItemProvider(object: "width test" as NSString)]),
               "The shelf must accept the test drop")
        try await settle()
        expect(panel.frame.width == 150, "Adding the first item must expand the shelf")
        manager.minimizeShelf()
        try await settle()
        expect(panel.frame.width == 22 && panel.alphaValue == 1 && manager.shelfViewModel.items.count == 1,
               "Minimizing a populated shelf must show a handle and preserve the cards")
        manager.expandShelf()
        try await settle()
        expect(panel.frame.width == 150 && panel.alphaValue == 1, "Expanding the handle must reopen the shelf")
        manager.shelfViewModel.clearAll()
        try await settle()
        expect(panel.frame.width == 64, "Removing the last item must restore the compact width")
        preferences.showBehavior = .dragStarts
        manager.showShelfWindow()
        manager.dragDidEnd() // Schedule hiding an empty shelf.
        preferences.showBehavior = .always
        try await settle()
        expect(panel.alphaValue == 1, "An old hide timer must not override Always Visible")
        preferences.showBehavior = .dragStarts
        manager.showShelfWindow()
        manager.dragDidEnd()
        manager.dragDidBegin(source: "regression")
        try await settle()
        expect(panel.alphaValue == 1, "A new drag must cancel the old hide timer")
        manager.dragDidEnd(source: "regression")
        try await settle()
        expect(panel.alphaValue == 0, "An empty shelf should hide when the final drag ends")

        let model = ShelfViewModel()
        let item = ShelfItem(content: .text("menu test"))
        // The native context menu uses one toggle action for both labels.
        let view = NativeDragSource.DragView()
        view.item = item
        view.viewModel = model
        let event = NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                                      windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        expect(view.menu(for: event)?.items.first?.title == "Lock Item", "Unlocked menu label must offer locking")
        var locked = item
        locked.isLocked = true
        view.item = locked
        let menu = view.menu(for: event)!
        expect(menu.items.first?.title == "Unlock Item", "Locked menu label must offer unlocking")
        expect(menu.items.first?.action == NSSelectorFromString("toggleLock"), "Unlock must invoke the real toggle action")
        let statusPasteboard = NSPasteboard.withUniqueName()
        defer { statusPasteboard.releaseGlobally() }
        let statusFile = FileManager.default.temporaryDirectory.appendingPathComponent("Menu Bar File.pdf")
        expect(statusPasteboard.writeObjects([statusFile as NSURL]), "The test pasteboard must accept a file URL")
        let statusProviders = StatusItemDropView.providers(from: statusPasteboard)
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
        manager.dragDidBegin(source: "regression")
        manager.showDropShelfNearPointer()
        let nextSquare = NSApp.windows.compactMap { $0 as? NSPanel }.first {
            $0 !== panel && $0.isVisible && $0.frame.size == NSSize(width: 84, height: 84)
        }
        expect(nextSquare != nil && panel.isVisible && panel.alphaValue == 1 && panel.frame == sideFrame,
               "The cursor target must leave a populated side shelf visible at its original position")
        manager.dragDidEnd(source: "regression")
        try await settle()
        expect(nextSquare?.isVisible == false && panel.isVisible && panel.alphaValue == 1,
               "Ending the drag must dismiss the cursor target while keeping the populated side shelf visible")
        manager.shelfViewModel.clearAll()

        let screenshotFolder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: screenshotFolder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: screenshotFolder) }
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aB9sAAAAASUVORK5CYII=")!
        func writeScreenshot(_ name: String) throws {
            let url = screenshotFolder.appendingPathComponent(name)
            try png.write(to: url)
            let tag = Data([1])
            let result = tag.withUnsafeBytes {
                setxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", $0.baseAddress, $0.count, 0, 0)
            }
            expect(result == 0, "The test screenshot must have the macOS capture attribute")
        }
        try writeScreenshot("Old screenshot.png")
        var imported: [ShelfItem] = []
        let monitor = ScreenshotMonitor { imported.append(contentsOf: $0) }
        defer { monitor.stop() }
        try monitor.start(in: screenshotFolder)
        try png.write(to: screenshotFolder.appendingPathComponent("Ordinary image.png"))
        try writeScreenshot("New screenshot.png")
        try await Task.sleep(for: .milliseconds(2400))
        expect(imported.map(\.title) == ["New screenshot.png"], "Import only new screenshots, once")
        expect(monitor.detectedScreenshot, "A successful import should confirm setup")
        monitor.stop()
        try writeScreenshot("While paused.png")
        try monitor.start(in: screenshotFolder)
        try await Task.sleep(for: .milliseconds(1300))
        expect(imported.count == 1, "Resuming should skip screenshots already present")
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
        let exportsMonitor = ScreenshotMonitor(defaults: filterDefaults, screenshotsOnly: false) {
            exportBatches += 1
            exports.append(contentsOf: $0)
        }
        exportsMonitor.extensions = ".PDF"
        try exportsMonitor.start(in: exportsFolder)
        defer { exportsMonitor.stop() }
        try ScreenshotMonitor.shared.start(in: screenshotFolder)
        try ScreenshotMonitor.downloads.start(in: screenshotFolder)
        try writeScreenshot("Shared screenshot.png")
        try Data([1]).write(to: screenshotFolder.appendingPathComponent("Incomplete.zip.crdownload"))
        try Data([1]).write(to: screenshotFolder.appendingPathComponent("Finished.zip"))
        try Data([1]).write(to: exportsFolder.appendingPathComponent("Report.pdf"))
        try Data([1]).write(to: exportsFolder.appendingPathComponent("Summary.pdf"))
        try Data([1]).write(to: exportsFolder.appendingPathComponent("Notes.txt"))
        try await Task.sleep(for: .milliseconds(3500))
        expect(manager.shelfViewModel.items.map(\.title).sorted() == ["Finished.zip", "Shared screenshot.png"],
               "A shared folder must import a screenshot once, include finished files and skip temporary files")
        expect(exports.map(\.title) == ["Report.pdf", "Summary.pdf"] && exportBatches == 1,
               "A second monitor must apply its filter and deliver nearby arrivals together")
        manager.shelfViewModel.clearAll()
        manager.hideShelfWindow()
        print("Passed \(checks) window and menu regression checks")
    }
}
