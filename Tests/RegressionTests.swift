import AppKit
import UniformTypeIdentifiers

@main
struct RegressionTests {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        var checks = 0
        func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
            checks += 1
            guard condition() else { fatalError(message) }
        }
        func load(_ model: ShelfViewModel, _ providers: [NSItemProvider]) async -> Bool {
            await withCheckedContinuation { continuation in
                model.onDropFinished = { continuation.resume(returning: true) }
                if !model.handleDroppedProviders(providers) { continuation.resume(returning: false) }
            }
        }
        func text(_ item: ShelfItem) -> String? {
            if case .text(let value) = item.content { return value }
            return nil
        }

        var visibility = ShelfVisibilityState()
        expect(visibility.canAutoHide, "Empty idle shelf should auto-hide")
        visibility.apply(mode: .always)
        expect(visibility.desiredVisible && !visibility.canAutoHide, "Always mode must show immediately and reject old hide tasks")
        visibility.apply(mode: .shortcut)
        expect(!visibility.desiredVisible && !visibility.canAutoHide, "Manual mode must hide on entry and disable auto-hide")
        visibility.itemCount = 1
        visibility.apply(mode: .dragStarts)
        expect(visibility.desiredVisible && !visibility.canAutoHide, "Returning to drag mode must show existing items")
        visibility.itemCount = 0
        visibility.dragSources = ["monitor", "shelf"]
        expect(!visibility.canAutoHide, "An active drag blocks auto-hide")
        visibility.dragSources.remove("monitor")
        expect(!visibility.canAutoHide, "One drag monitor ending must not end the native session")
        visibility.dragSources.removeAll()
        visibility.isLoadingDrop = true
        expect(!visibility.canAutoHide, "Slow provider loading blocks auto-hide")
        visibility.isLoadingDrop = false
        expect(visibility.canAutoHide, "Hide becomes eligible when the last load finishes")

        visibility.hasDropError = true
        expect(!visibility.canAutoHide, "A drop error must remain visible until dismissed")
        visibility.hasDropError = false

        let stackModel = ShelfViewModel()
        let fileProviders = ["One.pdf", "Two.pdf"].map { name in
            let provider = NSItemProvider()
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            provider.registerDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier, visibility: .all) { done in
                done(Data(url.absoluteString.utf8), nil)
                return nil
            }
            return provider
        }
        let acceptedStack = await load(stackModel, fileProviders)
        expect(acceptedStack && stackModel.stacks.count == 1, "One drop of multiple files should create one stack")
        let stack = stackModel.stacks[0]
        expect(stackModel.stackItems(stack).map(\.title) == ["One.pdf", "Two.pdf"], "Stack drag preserves original drop order")
        let sortModel = ShelfViewModel()
        sortModel.restoreSavedItems(stackModel.items, stacks: [stack])
        sortModel.addItems([ShelfItem(content: .text("Alpha"))])
        expect(sortModel.displayItems(sortedBy: .name).map(\.title) == ["Alpha", "One.pdf", "Two.pdf"],
               "Name sorting must move the stack as a group")
        expect(sortModel.displayItems(sortedBy: .type).map(\.title) == ["One.pdf", "Two.pdf", "Alpha"],
               "Type sorting must group items by type")
        expect(sortModel.displayItems(sortedBy: .newestFirst).map(\.title) == ["Alpha", "One.pdf", "Two.pdf"],
               "Newest first must preserve order within the stack")
        expect(sortModel.items.map(\.title) == ["One.pdf", "Two.pdf", "Alpha"],
               "Display sorting must preserve stored order")
        let folderShelf = ShelfViewModel()
        let first = ShelfItem(content: .text("Folder first"))
        let unrelated = ShelfItem(content: .text("Other folder"))
        let secondArrival = ShelfItem(content: .text("Folder second"))
        let previous = folderShelf.addItemsToFolderStack([first], continuing: [])
        folderShelf.addItems([unrelated])
        let continued = folderShelf.addItemsToFolderStack([secondArrival], continuing: previous)
        expect(folderShelf.stacks.first?.members == [first.id, secondArrival.id],
               "Later folder arrivals must join their original stack")
        expect(folderShelf.displayItems(sortedBy: .oldestFirst).map(\.id) == [first.id, secondArrival.id, unrelated.id],
               "A continued folder stack must render together despite interleaved arrivals")
        if let stack = folderShelf.stacks.first { folderShelf.splitStack(stack.id) }
        let fresh = ShelfItem(content: .text("After split"))
        expect(folderShelf.addItemsToFolderStack([fresh], continuing: continued) == [fresh.id],
               "Splitting a folder stack must start a fresh group on the next arrival")
        let sizeModel = ShelfViewModel()
        sizeModel.addItems([
            ShelfItem(content: .text("Small")),
            ShelfItem(content: .link(URL(string: "https://example.com")!, title: "Unknown")),
            ShelfItem(content: .text("Larger item"))
        ])
        expect(sizeModel.displayItems(sortedBy: .largestFirst).map(\.title) == ["Larger item", "Small", "Unknown"],
               "Largest First must put unknown sizes last")
        expect(sizeModel.displayItems(sortedBy: .smallestFirst).map(\.title) == ["Small", "Larger item", "Unknown"],
               "Smallest First must reverse the known sizes")
        stackModel.toggleStack(stack.id)
        expect(stackModel.expandedStacks.contains(stack.id), "A stack can expand")
        stackModel.removeItem(stackModel.items[0])
        expect(stackModel.stacks.isEmpty && stackModel.expandedStacks.isEmpty && stackModel.items.count == 1,
               "A stack dissolves when only one file remains")

        expect(stackModel.restoreLastRemoved() && stackModel.stacks.count == 1,
               "Restoring a removed stack member should rebuild its group")
        let stackIDs = Set(stackModel.items.map(\.id))
        stackModel.finishDrag(itemIDs: stackIDs, operation: [], keepItems: false)
        expect(!stackModel.canRestoreLastRemoved && stackModel.items.count == 2,
               "Cancelling a drag should not record a removal")
        stackModel.finishDrag(itemIDs: stackIDs, operation: .copy, keepItems: false)
        expect(stackModel.items.isEmpty && stackModel.restoreLastRemoved(), "Restore the entire last drag")
        expect(stackModel.items.map(\.title) == ["One.pdf", "Two.pdf"] && stackModel.stacks.count == 1,
               "Restoring a batch should keep the order and stack")
        expect(!stackModel.restoreLastRemoved(), "Restore is consumed once")

        let model = ShelfViewModel()
        let unsupported = NSItemProvider()
        unsupported.registerDataRepresentation(forTypeIdentifier: "com.plupo.opaque", visibility: .all) { done in
            done(Data([1]), nil); return nil
        }
        expect(!model.handleDroppedProviders([unsupported]), "Unknown-only drops must be rejected")
        let multi = NSItemProvider()
        multi.registerDataRepresentation(forTypeIdentifier: "com.plupo.opaque", visibility: .all) { done in
            done(Data([1]), nil); return nil
        }
        multi.registerDataRepresentation(forTypeIdentifier: UTType.plainText.identifier, visibility: .all) { done in
            done(Data("hello".utf8), nil); return nil
        }
        let acceptedMulti = await load(model, [multi])
        expect(acceptedMulti && model.items.count == 1 && text(model.items[0]) == "hello", "Supported text after an opaque type must load")
        let fallback = NSItemProvider()
        fallback.registerDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier, visibility: .all) { done in
            done(nil, NSError(domain: "RegressionTest", code: 1)); return nil
        }
        fallback.registerDataRepresentation(forTypeIdentifier: UTType.utf8PlainText.identifier, visibility: .all) { done in
            done(Data("fallback".utf8), nil); return nil
        }
        let acceptedFallback = await load(model, [fallback])
        expect(acceptedFallback && text(model.items.last!) == "fallback", "A failed preferred representation must try the next supported type")

        let archiveURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("archive-test-" + UUID().uuidString, isDirectory: true)
            .appendingPathComponent("курсар.tar.gz")
        try FileManager.default.createDirectory(at: archiveURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let archiveBytes = Data([0x1f, 0x8b, 0x08, 0x00])
        try archiveBytes.write(to: archiveURL)
        defer { try? FileManager.default.removeItem(at: archiveURL.deletingLastPathComponent()) }
        for inPlace in [true, false] {
            let archive = NSItemProvider()
            archive.registerFileRepresentation(forTypeIdentifier: UTType.gzip.identifier,
                                               fileOptions: inPlace ? .openInPlace : [], visibility: .all) { done in
                done(archiveURL, inPlace, nil)
                return nil
            }
            let archiveModel = ShelfViewModel()
            let acceptedArchive = await load(archiveModel, [archive])
            expect(acceptedArchive && archiveModel.items.count == 1 && archiveModel.dropError == nil,
                   "Archives without a file-URL representation must appear on the shelf")
            guard case .file(let loadedURL) = archiveModel.items[0].content else {
                fatalError("Archive must remain a file")
            }
            expect(loadedURL.lastPathComponent == "курсар.tar.gz", "Compound extensions and Unicode filenames must survive")
            let loadedBytes = try Data(contentsOf: loadedURL)
            expect(loadedBytes == archiveBytes, "Imported archive bytes must remain unchanged")
            if !inPlace {
                expect(loadedURL != archiveURL, "Temporary provider files must be retained before their URL expires")
                try? FileManager.default.removeItem(at: loadedURL.deletingLastPathComponent())
            }
        }

        let item = model.items[0]
        model.finishDrag(itemID: item.id, operation: [], keepItems: false)
        expect(model.items.count == 2, "Rejected/cancelled drags must keep shelf content")
        model.toggleLock(for: item)
        model.finishDrag(itemID: item.id, operation: .copy, keepItems: false)
        expect(model.items.count == 2, "Locked items must survive a successful drag")
        model.toggleLock(for: item)
        expect(!model.items[0].isLocked, "The same toggle must unlock an item")
        model.finishDrag(itemID: item.id, operation: .copy, keepItems: true)
        expect(model.items.count == 2, "Keep-items preference must preserve accepted drags")
        model.finishDrag(itemID: item.id, operation: .copy, keepItems: false)
        expect(model.items.count == 1, "An accepted drag removes an unlocked item when requested")
        // Use current lock state, not the copy captured at drag start.
        let second = model.items[0]
        model.toggleLock(for: second)
        model.clearAll()
        expect(model.items.count == 1, "Clear all must retain locked items")

        let failed = NSItemProvider()
        failed.registerDataRepresentation(forTypeIdentifier: UTType.plainText.identifier, visibility: .all) { done in
            done(nil, NSError(domain: "RegressionTest", code: 2)); return nil
        }
        _ = await load(model, [failed])
        expect(model.dropError != nil && !model.isLoadingDrop, "Failed supported drops must finish and present feedback")

        if case .text(let value) = ShelfViewModel.decode("custom:plain text" as NSString, type: UTType.plainText.identifier, name: nil) {
            expect(value == "custom:plain text", "Plain text with a colon must remain text")
        } else { fatalError("Text was misclassified as a URL") }
        expect(ShelfViewModel.decode("https://example.com" as NSString, type: UTType.fileURL.identifier, name: nil) == nil,
               "Web links must not be accepted as local files")
        model.dismissDropError()
        expect(model.dropError == nil, "The user must be able to dismiss drop feedback")
        let richOnly = NSItemProvider()
        richOnly.registerDataRepresentation(forTypeIdentifier: UTType.rtf.identifier, visibility: .all) { done in
            done(Data("{\\rtf1 raw}".utf8), nil); return nil
        }
        expect(!model.handleDroppedProviders([richOnly]), "Rich-text bytes must not be shown as plain text")
        let safeID = UUID()
        let export = PlupoTemporaryFiles.writeExport(Data("private".utf8), itemID: safeID, fileName: "../../outside.txt")!
        defer { try? FileManager.default.removeItem(at: export.deletingLastPathComponent()) }
        expect(export.deletingLastPathComponent().lastPathComponent == safeID.uuidString, "Export filenames must not escape their directory")
        let permissions = try FileManager.default.attributesOfItem(atPath: export.path)[.posixPermissions] as! NSNumber
        expect(permissions.intValue == 0o600, "Temporary exports must be private")
        let writer = ShelfItem(content: .text("original text")).pasteboardWriter() as? NSPasteboardItem
        expect(writer?.string(forType: .string) == "original text" && writer?.string(forType: .fileURL) != nil,
               "Text must export both plain text and a Finder-compatible file")
        if let path = writer?.string(forType: .fileURL).flatMap(URL.init(string:)) {
            try? FileManager.default.removeItem(at: path.deletingLastPathComponent())
        }
        let clipboardShelf = ShelfViewModel()
        let clipboard = NSPasteboard.withUniqueName()
        defer { clipboard.releaseGlobally() }
        let clip = ShelfItem(content: .text("Shelf clipboard test"))
        clipboardShelf.addItems([clip, ShelfItem(content: .text("Unselected"))])
        clipboardShelf.select(clip.id, extending: false)
        expect(clipboardShelf.copySelection(to: clipboard), "Copy must publish the selected card")
        expect(clipboard.pasteboardItems?.compactMap { $0.string(forType: .string) } == ["Shelf clipboard test"],
               "Copy must preserve text and exclude unselected cards")
        clipboardShelf.selectAll()
        expect(clipboardShelf.selectedIDs.count == 2, "Select All must include every card")
        clipboardShelf.setSelectionLocked(true)
        expect(clipboardShelf.items.allSatisfy(\.isLocked), "Lock Selected must lock every selected card")
        clipboardShelf.setSelectionLocked(false)
        expect(clipboardShelf.items.allSatisfy { !$0.isLocked }, "Unlock Selected must unlock every selected card")
        clipboardShelf.removeSelection()
        expect(clipboardShelf.items.isEmpty && clipboardShelf.restoreLastRemoved() && clipboardShelf.items.count == 2,
               "Remove Selected must be restorable as one batch")

        let archiveRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: archiveRoot) }
        let sources = try ["First", "Second"].map { name in
            let folder = archiveRoot.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("Report.txt")
            try Data(name.utf8).write(to: file)
            return file
        }
        let archive = try PlupoTemporaryFiles.createZIP(from: sources, in: archiveRoot.appendingPathComponent("Output"))
        let extracted = archiveRoot.appendingPathComponent("Extracted")
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-q", archive.path, "-d", extracted.path]
        try unzip.run()
        unzip.waitUntilExit()
        let archivedNames = try FileManager.default.contentsOfDirectory(atPath: extracted.path).sorted()
        expect(unzip.terminationStatus == 0 && archivedNames == ["Report 2.txt", "Report.txt"],
               "ZIP must preserve both files when names collide")
        expect(sources.allSatisfy { FileManager.default.fileExists(atPath: $0.path) },
               "ZIP creation must preserve the original files")

        let persistenceRoot = archiveRoot.appendingPathComponent("Persistence")
        try FileManager.default.createDirectory(at: persistenceRoot, withIntermediateDirectories: false)
        let shelfLocation = persistenceRoot.appendingPathComponent("Shelf.plist")
        let defaultsName = "Plupo.PersistenceTests.\(UUID())"
        let prefs = UserDefaults(suiteName: defaultsName)!
        defer { prefs.removePersistentDomain(forName: defaultsName) }
        prefs.set(true, forKey: "saveShelfContentBetweenLaunches")
        let source = persistenceRoot.appendingPathComponent("External.txt")
        try Data("file".utf8).write(to: source)
        let seed = ShelfViewModel()
        let saved = ShelfPersistence(model: seed, location: shelfLocation, defaults: prefs)
        let file = ShelfItem(content: .file(source))
        seed.addItems([file, ShelfItem(content: .text("Saved note"))], asStack: true)
        saved.close()
        let valid = try Data(contentsOf: shelfLocation)
        func checkBlocked(_ bytes: Data) async throws {
            try bytes.write(to: shelfLocation, options: .atomic)
            let shelf = ShelfViewModel()
            let store = ShelfPersistence(model: shelf, location: shelfLocation, defaults: prefs)
            expect(store.loadResult == .failed && shelf.persistenceMessage != nil, "Unreadable shelf must report recovery")
            try await Task.sleep(for: .milliseconds(500))
            let afterLaunch = try Data(contentsOf: shelfLocation)
            expect(afterLaunch == bytes, "Opening an unreadable shelf must preserve its bytes")
            shelf.addItems([ShelfItem(content: .text("New note"))])
            try await Task.sleep(for: .milliseconds(500))
            store.close()
            let afterClose = try Data(contentsOf: shelfLocation)
            expect(afterClose == bytes, "Editing and closing must preserve an unreadable shelf")
        }
        var plist = try PropertyListSerialization.propertyList(from: valid, format: nil) as! [String: Any]
        plist["version"] = 99
        try await checkBlocked(Data("corrupt".utf8))
        try await checkBlocked(PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0))
        plist.removeValue(forKey: "version")
        let legacy = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
        let entries = plist["items"] as! [[String: Any]]
        plist["items"] = entries + [entries[0]]
        try await checkBlocked(PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0))
        try legacy.write(to: shelfLocation, options: .atomic)
        try FileManager.default.removeItem(at: source)
        let partialShelf = ShelfViewModel()
        let partial = ShelfPersistence(model: partialShelf, location: shelfLocation, defaults: prefs)
        expect(partial.loadResult == .partial && partialShelf.items.count == 2, "Legacy shelf must retain unavailable file cards")
        partial.close()
        let afterPartial = try Data(contentsOf: shelfLocation)
        expect(afterPartial == legacy, "Partial restore must preserve the snapshot without edits")
        let reconnectedShelf = ShelfViewModel()
        let reconnected = ShelfPersistence(model: reconnectedShelf, location: shelfLocation, defaults: prefs)
        reconnectedShelf.addItems([ShelfItem(content: .text("Added while drive is absent"))])
        reconnected.save()
        let updatedData = try Data(contentsOf: shelfLocation)
        let updated = try PropertyListSerialization.propertyList(from: updatedData, format: nil) as! [String: Any]
        let updatedEntries = updated["items"] as! [[String: Any]]
        expect(updatedEntries.count == 3 && NSDictionary(dictionary: updatedEntries[0]) == NSDictionary(dictionary: entries[0]),
               "Saving other cards must retain the unavailable card and its original bookmark")
        try Data("file".utf8).write(to: source)
        try reconnected.reconnect(file.id, choosing: source)
        expect(reconnectedShelf.items.first?.id == file.id && reconnectedShelf.items.first?.exportURL?.path == source.path,
               "Reconnecting must restore the file on the original card")
        reconnectedShelf.addItems([ShelfItem(content: .text("Pending change"))])
        try reconnected.setEnabled(false)
        try await Task.sleep(for: .milliseconds(500))
        reconnected.close()
        expect(!FileManager.default.fileExists(atPath: shelfLocation.path), "Disabling must cancel pending writes")

        prefs.set(true, forKey: "rememberShelfBetweenLaunches")
        let blockedParent = persistenceRoot.appendingPathComponent("Blocked")
        let unwritable = blockedParent.appendingPathComponent("Shelf.plist")
        let failedShelf = ShelfViewModel()
        let failedSave = ShelfPersistence(model: failedShelf, location: unwritable, defaults: prefs)
        expect(failedSave.loadResult == .missing, "A new shelf must recognize a missing snapshot")
        try Data().write(to: blockedParent)
        failedShelf.addItems([ShelfItem(content: .text("Must not disappear"))])
        failedSave.save()
        expect(failedShelf.persistenceMessage != nil && failedShelf.items.count == 1, "Write errors must be visible and keep unsaved cards")
        try FileManager.default.removeItem(at: blockedParent)
        failedSave.retry()
        expect(failedShelf.persistenceMessage == nil && FileManager.default.fileExists(atPath: unwritable.path),
               "Retry must save pending cards after a write error")
        failedSave.close()

        let privacyLocation = persistenceRoot.appendingPathComponent("Privacy.plist")
        prefs.removeObject(forKey: "saveShelfContentBetweenLaunches")
        let privateShelf = ShelfViewModel()
        let privateStore = ShelfPersistence(model: privateShelf, location: privacyLocation, defaults: prefs)
        let sensitive = ShelfItem(content: .text("Sensitive sample"))
        privateShelf.addItems([file, sensitive])
        privateStore.save()
        func savedEntries() throws -> [[String: Any]] {
            let data = try Data(contentsOf: privacyLocation)
            let contents = try PropertyListSerialization.propertyList(from: data, format: nil) as! [String: Any]
            return contents["items"] as! [[String: Any]]
        }
        let defaultEntries = try savedEntries()
        expect(defaultEntries.count == 1, "New profiles must persist file cards only")
        let snapshotPermissions = try FileManager.default.attributesOfItem(atPath: privacyLocation.path)[.posixPermissions] as? NSNumber
        expect(snapshotPermissions?.intValue == 0o600, "The atomically installed shelf snapshot must have private permissions")
        privateStore.setSaveInlineContent(true)
        let optedInEntries = try savedEntries()
        expect(optedInEntries.count == 2, "Opt-in must save inline content")
        privateStore.close()

        prefs.removeObject(forKey: "saveShelfContentBetweenLaunches")
        let upgradeShelf = ShelfViewModel()
        let upgrade = ShelfPersistence(model: upgradeShelf, location: privacyLocation, defaults: prefs)
        expect(upgrade.hasLegacyContent && upgradeShelf.items.count == 2, "Upgrade must offer a choice and retain earlier data")
        upgradeShelf.addItems([ShelfItem(content: .text("New sensitive sample"))])
        upgrade.save()
        let pendingEntries = try savedEntries()
        expect(pendingEntries.count == 2, "Pending upgrade choice must retain old content without adding new content")
        upgrade.setSaveInlineContent(false)
        let purgedEntries = try savedEntries()
        expect(purgedEntries.count == 1 && upgradeShelf.items.count == 3,
               "Opt-out must remove saved content while keeping session cards")
        upgrade.close()
        let restarted = ShelfViewModel()
        let restoredPrivacy = ShelfPersistence(model: restarted, location: privacyLocation, defaults: prefs)
        expect(restarted.items.map(\.id) == [file.id], "Only the file card should return after opt-out")
        try restoredPrivacy.setEnabled(false)
        restoredPrivacy.close()
        expect(!FileManager.default.fileExists(atPath: privacyLocation.path), "Deleting the saved shelf must remove its snapshot")
        print("Passed \(checks) regression checks")
    }
}
