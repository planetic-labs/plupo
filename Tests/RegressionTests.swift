import AppKit
import Combine
import ImageIO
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

        let concurrent = ShelfViewModel()
        let queue = concurrent.operations
        var started = [Int]()
        var active = 0
        var peak = 0
        var release = false
        func waitUntil(_ ready: () -> Bool) async throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(4))
            while !ready() {
                guard ContinuousClock.now < deadline else { fatalError("Operation did not settle") }
                try await Task.sleep(for: .milliseconds(5))
            }
        }
        let ids = (0..<6).map { number in
            queue.submit(.init(title: String(number), symbol: "doc") { context in
                started.append(number)
                active += 1
                peak = max(active, peak)
                defer { active -= 1 }
                context.report(0.5, "running")
                while !release { try await Task.sleep(for: .milliseconds(5)) }
                return [ShelfItem(content: .text(String(number)))]
            })
        }
        try await waitUntil { active == 3 }
        expect(queue.cards.prefix(3).allSatisfy { $0.fraction == 0.5 } &&
               queue.cards.suffix(3).allSatisfy { $0.phase == .waiting }, "Track three running jobs independently")
        expect(concurrent.handleDroppedProviders([NSItemProvider(object: "normal" as NSString)]) &&
               concurrent.handleDroppedProviders([NSItemProvider(object: "second" as NSString)]), "Keep accepting regular drops")
        try await waitUntil { !concurrent.isLoadingDrop }
        expect(concurrent.items.map(\.title) == ["normal", "second"], "Ordinary imports bypass the action limit")
        queue.dismiss(ids[4])
        queue.dismiss(ids[1])
        try await waitUntil { started.contains(3) }
        expect(peak == 3 && !started.contains(4) && !started.contains(5), "Cancel waiting and running jobs separately")
        queue.limit = 4
        try await waitUntil { active == 4 }
        release = true
        try await waitUntil { queue.cards.isEmpty }
        expect(peak == 4 && concurrent.items.count == 6, "Increasing the limit drains the queue without cancelled results")
        var attempts = [UUID]()
        let failure = queue.submit(.init(title: "retry", symbol: "doc") { context in
            attempts.append(context.id)
            if attempts.count == 1 { throw CocoaError(.fileReadUnknown) }
            return [ShelfItem(content: .text("retried"))]
        })
        try await waitUntil { queue.cards.contains { if case .failed = $0.phase { return true }; return false } }
        queue.retry(failure)
        try await waitUntil { queue.cards.isEmpty }
        expect(Set(attempts).count == 2 && concurrent.items.contains { $0.title == "retried" }, "Retry with a new operation ID")
        let copyJobID = queue.submit(.init(title: "copy", symbol: "doc") { context in context.copied(); return [] })
        try await waitUntil { queue.cards.contains { if case .done = $0.phase { return true }; return false } }
        expect(queue.cards.first?.id == copyJobID, "Show temporary completion for clipboard output")
        try await waitUntil { queue.cards.isEmpty }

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
        visibility.dragSources = [.monitor, .shelf]
        expect(!visibility.canAutoHide, "An active drag blocks auto-hide")
        visibility.dragSources.remove(.monitor)
        expect(!visibility.canAutoHide, "One drag monitor ending must not end the native session")
        visibility.dragSources.removeAll()
        visibility.isLoadingDrop = true
        expect(!visibility.canAutoHide, "Slow provider loading blocks auto-hide")
        visibility.isLoadingDrop = false
        expect(visibility.canAutoHide, "Hide becomes eligible when the last load finishes")

        visibility.hasDropError = true
        expect(!visibility.canAutoHide, "A drop error must remain visible until dismissed")
        visibility.hasDropError = false

        expect(visibility.setFnRequests(side: true, pointer: true) == .show && visibility.showsSideShelf,
               "Fn can request both shelves")
        visibility.pointerPresentation = .holdingFn
        expect(!visibility.shouldAutoHide && visibility.setFnRequests(side: false, pointer: false) == .dismiss,
               "An Fn pointer target remains until Fn is released")
        visibility.pointerPresentation = .dragging
        _ = visibility.setFnRequests(side: false, pointer: true)
        expect(visibility.setFnRequests(side: false, pointer: false) == .none,
               "Releasing Fn must not close a pointer target opened by a drag")

        let secondaryScreen = CGRect(x: -800, y: 120, width: 800, height: 500)
        let shelfSize = CGSize(width: 150, height: 420)
        let right = ShelfGeometry.sideFrame(in: secondaryScreen, position: .right, size: shelfSize,
                                            offset: 200, legacyAlignment: .center, visible: true, collapsed: false)
        expect(right.maxX == secondaryScreen.maxX - 8 && right.maxY == secondaryScreen.maxY,
               "An offset side shelf must clamp inside the selected screen")
        let handle = ShelfGeometry.sideFrame(in: secondaryScreen, position: .left, size: shelfSize,
                                             offset: nil, legacyAlignment: .bottom, visible: true, collapsed: true)
        expect(handle.minX == secondaryScreen.minX && handle.size == CGSize(width: 22, height: 74),
               "The collapsed handle must use the active screen's left edge")

        let pointerFrame = ShelfGeometry.pointerFrame(in: secondaryScreen, pointer: CGPoint(x: -10, y: 130),
                                                       size: 84, horizontalOffset: 150, downwardOffset: 150)
        expect(pointerFrame.maxX == secondaryScreen.maxX && pointerFrame.minY == secondaryScreen.minY,
               "The pointer target must stay inside the chosen screen")

        let atomicModel = ShelfViewModel()
        var published: [ShelfViewModel.Contents] = []
        let subscription = atomicModel.$contents.dropFirst().sink { published.append($0) }
        atomicModel.addItems([ShelfItem(content: .text("First")), ShelfItem(content: .text("Second"))], asStack: true)
        expect(published.count == 1 && published.first?.stacks.first?.members == atomicModel.items.map(\.id),
               "Adding a stack must publish its cards and membership together")
        subscription.cancel()

        var shortcut = ShelfShortcutSequence()
        expect(shortcut.press(togglesShelf: true, allowsDoublePress: true, openedPointerShelf: false) == .waitForSecondPress
               && shortcut.timeout() == .toggleShelf, "One F5 in the shared binding toggles the side shelf after the wait")
        _ = shortcut.press(togglesShelf: true, allowsDoublePress: true, openedPointerShelf: false)
        expect(shortcut.press(togglesShelf: true, allowsDoublePress: true, openedPointerShelf: false) == .addFromClipboard
               && shortcut.timeout() == .none, "Two F5 presses add from the clipboard without toggling the shelf")
        _ = shortcut.press(togglesShelf: true, allowsDoublePress: true, openedPointerShelf: false)
        expect(shortcut.press(togglesShelf: true, allowsDoublePress: true, openedPointerShelf: true) == .none
               && shortcut.timeout() == .none, "Opening the pointer shelf consumes F5 and clears the pending side action")
        _ = shortcut.press(togglesShelf: false, allowsDoublePress: true, openedPointerShelf: false)
        expect(shortcut.timeout() == .none, "Clipboard-only double F5 has no single-press action")

        expect(ShelfColor("#f00")?.representations.first?.value == "#FF0000"
               && ShelfColor("rgb(255, 0, 0)")?.representations.first?.value == "#FF0000"
               && ShelfColor("hsl(0, 100%, 50%)")?.representations.first?.value == "#FF0000",
               "The three color formats should resolve to the same RGB value")
        expect(ShelfColor("rgb(256, 0, 0)") == nil && ShelfColor("hsl(nan, 50%, 50%)") == nil,
               "Invalid color components must remain plain text")
        let archivedColor = try NSKeyedArchiver.archivedData(withRootObject: NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1),
                                                             requiringSecureCoding: true)
        if case .text(let color) = ShelfViewModel.decode(archivedColor as NSData, type: NSPasteboard.PasteboardType.color.rawValue, name: nil) {
            expect(color == "#FF0000", "A native color should retain its RGB values")
        } else {
            expect(false, "A native color should import as a color string")
        }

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
        sortModel.restoreSavedItems(stackModel.items)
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
        let previous = folderShelf.addItemsToFolderStack([first], continuing: nil)
        folderShelf.addItems([unrelated])
        let continued = folderShelf.addItemsToFolderStack([secondArrival], continuing: previous)
        expect(folderShelf.stacks.first?.members == [first.id, secondArrival.id],
               "Later folder arrivals must join their original stack")
        expect(folderShelf.displayItems(sortedBy: .oldestFirst).map(\.id) == [first.id, secondArrival.id, unrelated.id],
               "A continued folder stack must render together despite interleaved arrivals")
        if let stack = folderShelf.stacks.first { folderShelf.splitStack(stack.id) }
        let fresh = ShelfItem(content: .text("After split"))
        expect(folderShelf.addItemsToFolderStack([fresh], continuing: continued) != continued && folderShelf.stacks.isEmpty,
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

        let textURL = archiveURL.deletingLastPathComponent().appendingPathComponent("mY3x.txt")
        try Data("Example contents".utf8).write(to: textURL)
        let textFile = NSItemProvider()
        textFile.registerFileRepresentation(forTypeIdentifier: UTType.plainText.identifier,
                                            fileOptions: .openInPlace, visibility: .all) { done in
            done(textURL, true, nil)
            return nil
        }
        let textFileModel = ShelfViewModel()
        let acceptedTextFile = await load(textFileModel, [textFile])
        expect(acceptedTextFile && textFileModel.items.first?.title == "mY3x.txt",
               "A named text file advertised as text keeps its filename")
        guard case .file(let importedTextURL) = textFileModel.items.first?.content else {
            fatalError("A text file offered in place must stay a file")
        }
        expect(importedTextURL == textURL, "A text file offered in place keeps its original URL")

        let messageURL = archiveURL.deletingLastPathComponent().appendingPathComponent("Message.eml")
        let messageData = Data("Subject: Regression check\r\n\r\nMessage body.".utf8)
        try messageData.write(to: messageURL)
        let messageProvider = NSItemProvider()
        messageProvider.suggestedName = "Regression email"
        messageProvider.registerFileRepresentation(forTypeIdentifier: UTType.emailMessage.identifier,
                                                   fileOptions: [], visibility: .all) { done in
            done(messageURL, false, nil)
            return nil
        }
        let messageShelf = ShelfViewModel()
        let acceptedMessage = await load(messageShelf, [messageProvider])
        guard acceptedMessage, case .file(let savedMessage)? = messageShelf.items.first?.content else {
            fatalError("A provider-backed message must be added as an email file")
        }
        defer { try? FileManager.default.removeItem(at: savedMessage.deletingLastPathComponent()) }
        let savedMessageData = try Data(contentsOf: savedMessage)
        expect(savedMessage.pathExtension == "eml" && savedMessageData == messageData,
               "Import must retain the original email file bytes and extension")

        let trashedFolder = archiveURL.deletingLastPathComponent()
            .appendingPathComponent(".Trashes/\(getuid())", isDirectory: true)
        try FileManager.default.createDirectory(at: trashedFolder, withIntermediateDirectories: true)
        let trashShelf = ShelfViewModel()
        let original = ShelfItem(content: .file(messageURL))
        trashShelf.addItems([original])
        let trashedFile = trashedFolder.appendingPathComponent(messageURL.lastPathComponent)
        try FileManager.default.moveItem(at: messageURL, to: trashedFile)
        trashShelf.refreshTrashLocations()
        expect(trashShelf.items.first?.id == original.id && trashShelf.items.first?.isInTrash == true,
               "A file moved to a volume Trash must keep its card and show its Trash state")
        try FileManager.default.moveItem(at: trashedFile, to: messageURL)
        trashShelf.refreshTrashLocations()
        expect(trashShelf.items.first?.isInTrash == false && trashShelf.items.first?.title == "Message.eml",
               "Moving an original back must clear its Trash state")

        let item = model.items[0]
        model.finishDrag(itemIDs: [item.id], operation: [], keepItems: false)
        expect(model.items.count == 2, "Rejected/cancelled drags must keep shelf content")
        model.toggleLock(for: item)
        model.finishDrag(itemIDs: [item.id], operation: .copy, keepItems: false)
        expect(model.items.count == 2, "Locked items must survive a successful drag")
        model.toggleLock(for: item)
        expect(!model.items[0].isLocked, "The same toggle must unlock an item")
        model.finishDrag(itemIDs: [item.id], operation: .copy, keepItems: true)
        expect(model.items.count == 2, "Keep-items preference must preserve accepted drags")
        model.finishDrag(itemIDs: [item.id], operation: .copy, keepItems: false)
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
        for type in [UTType.fileURL, .url] {
            expect(ShelfViewModel.decode("file://remote.example/share/report.pdf" as NSString,
                                         type: type.identifier, name: nil) == nil,
                   "Remote file URLs must be rejected on either URL import path")
        }
        expect(ShelfItem.isLocalFileURL(URL(string: "file://localhost/tmp/report.pdf")!),
               "Localhost file URLs must remain valid")
        let customAddress = "plupo-test://example/item"
        let customLink = ShelfViewModel.decode(customAddress as NSString, type: UTType.url.identifier, name: "Trusted PDF")!
        let customCard = ShelfItem(content: customLink)
        expect(customCard.title == customAddress && customCard.exportURL == nil
                   && (customCard.pasteboardWriter() as? NSString) as String? == customAddress,
               "A custom scheme must show its actual address and leave the shelf as plain text")
        model.dismissDropError()
        expect(model.dropError == nil, "The user must be able to dismiss drop feedback")
        let richOnly = NSItemProvider()
        richOnly.registerDataRepresentation(forTypeIdentifier: UTType.rtf.identifier, visibility: .all) { done in
            done(Data("{\\rtf1 raw}".utf8), nil); return nil
        }
        expect(!model.handleDroppedProviders([richOnly]), "Rich-text bytes must not be shown as plain text")
        let limited = ShelfViewModel(importTimeout: 0.15)
        let silent = NSItemProvider()
        silent.registerDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier, visibility: .all) { _ in
            Progress(totalUnitCount: 1)
        }
        let delayed = NSItemProvider()
        delayed.registerDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier, visibility: .all) { done in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                done(Data("file:///tmp/late-file".utf8), nil)
            }
            return Progress(totalUnitCount: 1)
        }
        delayed.registerDataRepresentation(forTypeIdentifier: UTType.plainText.identifier, visibility: .all) { done in
            done(Data("Fallback".utf8), nil)
            return nil
        }
        let fast = NSItemProvider(object: "Fast" as NSString)
        let acceptedLimited = await load(limited, [silent, delayed, fast])
        expect(acceptedLimited && !limited.isLoadingDrop && limited.items.map(\.title) == ["Fallback", "Fast"],
               "Timeouts must unblock imports, try fallbacks and preserve the original order")
        try await Task.sleep(for: .milliseconds(650))
        expect(limited.items.count == 2 && limited.dropError != nil, "Late responses must never add cards")
        let safeID = UUID()
        let export = PlupoTemporaryFiles.writeExport(Data("private".utf8), itemID: safeID, fileName: "../../outside.txt")!
        defer { try? FileManager.default.removeItem(at: export.deletingLastPathComponent()) }
        expect(export.deletingLastPathComponent().lastPathComponent == safeID.uuidString, "Export filenames must not escape their directory")
        let permissions = try FileManager.default.attributesOfItem(atPath: export.path)[.posixPermissions] as! NSNumber
        expect(permissions.intValue == 0o600, "Temporary exports must be private")
        let printSpoolPDF = URL(fileURLWithPath: "/private/var/folders/ab/token/T/printing.123.4/Document.pdf")
        expect(PlupoTemporaryFiles.isPrintSpoolPDF(printSpoolPDF), "A print spool PDF must be retained during opening")
        expect(!PlupoTemporaryFiles.isPrintSpoolPDF(printSpoolPDF.deletingPathExtension().appendingPathExtension("txt")),
               "The print path must not capture non-PDF files")
        expect(!PlupoTemporaryFiles.isPrintSpoolPDF(URL(fileURLWithPath: "/Users/example/printing.123.4/Document.pdf")),
               "Ordinary PDFs must keep their original file references")

        let pngSample = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aB9sAAAAASUVORK5CYII=")!
        // A valid 1-bit TIFF keeps the encoded bytes below the import limit while exceeding the pixel limit.
        let width: UInt32 = 8192
        let height: UInt32 = 4096
        let rasterLength = width * height / 8
        var largeTIFF = Data([0x49, 0x49, 42, 0, 8, 0, 0, 0])
        let tags: [(UInt16, UInt16, UInt32)] = [
            (256, 4, width), (257, 4, height), (258, 3, 1), (259, 3, 1),
            (262, 3, 1), (273, 4, 122), (277, 3, 1), (278, 4, height), (279, 4, rasterLength)
        ]
        func appendTIFFInteger<T: FixedWidthInteger>(_ value: T) {
            var littleEndian = value.littleEndian
            withUnsafeBytes(of: &littleEndian) { largeTIFF.append(contentsOf: $0) }
        }
        appendTIFFInteger(UInt16(tags.count))
        for (tag, type, value) in tags {
            appendTIFFInteger(tag)
            appendTIFFInteger(type)
            appendTIFFInteger(UInt32(1))
            appendTIFFInteger(value)
        }
        appendTIFFInteger(UInt32(0))
        largeTIFF.append(Data(count: Int(rasterLength)))
        let oversizedSource = CGImageSourceCreateWithData(largeTIFF as CFData, nil)!
        let oversizedProperties = CGImageSourceCopyPropertiesAtIndex(oversizedSource, 0, nil) as? [CFString: Any]
        expect(oversizedProperties?[kCGImagePropertyPixelWidth] as? Int == Int(width)
                   && ShelfItem.importableImageSource(largeTIFF) == nil,
               "Dimensions must be rejected before attempting to decode oversized image pixels")
        let mismatchedImage = ShelfViewModel.decode(pngSample as NSData, type: UTType.jpeg.identifier, name: "../photo.command")!
        let pngCard = ShelfItem(content: mismatchedImage)
        let imageActions: [(ShelfImageAction, String)] = [
            (.resize(1), "png"), (.convert(.tiff), "tiff"), (.compress(0.7), "jpg"),
            (.stripMetadata, "png"), (.stitch(horizontal: true), "png"), (.pdf, "pdf")
        ]
        for (action, suffix) in imageActions {
            let result = try action.run([pngCard, pngCard])
            defer {
                for file in result.files {
                    try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
                }
            }
            expect(result.errors.isEmpty && !result.files.isEmpty, "Image action must produce readable output: \(action)")
            for file in result.files {
                expect(file.pathExtension == suffix, "Image action must use the actual output extension")
                if suffix == "pdf" {
                    expect(CGPDFDocument(file as CFURL)?.numberOfPages == 2, "PDF must contain one page per image")
                } else {
                    let source = CGImageSourceCreateWithURL(file as CFURL, nil)
                    let image = source.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
                    let width = file.lastPathComponent == "Combined Images.png" ? 2 : 1
                    expect(image?.width == width && image?.height == 1, "Image output must decode at its expected dimensions")
                }
            }
        }
        let pngExport = pngCard.exportURL!
        defer { try? FileManager.default.removeItem(at: pngExport.deletingLastPathComponent()) }
        let exportedPNG = try Data(contentsOf: pngExport)
        expect(pngExport.lastPathComponent == "photo.png" && exportedPNG == pngSample,
               "Image export must use the byte format instead of the advertised UTI or filename")
        let controlName = ShelfItem(content: .image(pngSample, name: "shot\u{202E}\u{0007}"))
        expect(controlName.title == "shot.png", "An image without a suffix must get one and lose format and control characters")
        let longName = ShelfItem(content: .image(pngSample, name: String(repeating: "界", count: 160) + ".gif"))
        expect(longName.title.utf8.count <= 120 && longName.title.hasSuffix(".png"), "Image names must fit the byte limit")
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8,
                                      samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB,
                                      bytesPerRow: 0, bitsPerPixel: 0)!
        bitmap.bitmapData!.initialize(repeating: 128, count: bitmap.bytesPerPlane)
        let jpeg = bitmap.representation(using: .jpeg, properties: [:])!
        for suffix in ["jpg", "jpeg"] {
            let name = "photo." + suffix
            expect(ShelfItem(content: .image(jpeg, name: name)).title == name, "Valid JPEG extensions must be preserved")
        }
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
        let archiveParent = archiveRoot.appendingPathComponent("Output")
        try FileManager.default.createDirectory(at: archiveParent, withIntermediateDirectories: false)
        let marker = archiveParent.appendingPathComponent("Keep.txt")
        try Data("keep".utf8).write(to: marker)
        let archive = try PlupoTemporaryFiles.createZIP(from: sources, in: archiveParent)
        do {
            _ = try PlupoTemporaryFiles.createZIP(from: [archiveRoot.appendingPathComponent("Missing.txt")], in: archiveParent)
            fatalError("A missing input must fail ZIP creation")
        } catch { }
        let markerContents = try Data(contentsOf: marker)
        expect(markerContents == Data("keep".utf8), "An archive failure must not remove pre-existing content")
        let alias = archiveRoot.appendingPathComponent("Source Link")
        let sourceDirectory = sources[0].deletingLastPathComponent()
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: sourceDirectory)
        do {
            _ = try PlupoTemporaryFiles.createZIP(from: [sourceDirectory], in: alias.appendingPathComponent("Nested"))
            fatalError("ZIP output must not be created inside its input through a symbolic link")
        } catch { }
        let savedArchive = try PlupoTemporaryFiles.keepFile(archive, in: archiveRoot.appendingPathComponent("Managed"))
        let sessions = archiveRoot.appendingPathComponent("Sessions")
        let live = sessions.appendingPathComponent("session-\(getpid())-\(UUID())")
        let expired = sessions.appendingPathComponent("session-\(Int32.max)-\(UUID())")
        let recent = sessions.appendingPathComponent("session-\(Int32.max)-\(UUID())")
        for folder in [live, expired, recent] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        for folder in [live, expired] {
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -90_000)], ofItemAtPath: folder.path)
        }
        PlupoTemporaryFiles.cleanupExpiredSessions(in: sessions)
        expect(FileManager.default.fileExists(atPath: live.path) && FileManager.default.fileExists(atPath: recent.path)
                   && !FileManager.default.fileExists(atPath: expired.path) && FileManager.default.fileExists(atPath: savedArchive.path),
               "Cleanup must protect live sessions, recent handoffs, and saved archives")
        do {
            let shelf = ShelfViewModel()
            let now = Date()
            func sample() throws -> PlupoTemporaryFiles.TemporaryFile {
                guard let url = PlupoTemporaryFiles.writeExport(Data([1,2,3]), itemID: UUID(), fileName: "Test.zip", kind: .archive),
                      let file = PlupoTemporaryFiles.inventory(includeInactive: false).first(where: { $0.path == url.resolvingSymlinksInPath().path })
                else { throw CocoaError(.fileNoSuchFile) }
                return file
            }
            let zip = try sample()
            let card = ShelfItem(content: .file(zip.url))
            let other = ShelfItem(content: .text("Keep undo"))
            shelf.addItems([card, other])
            shelf.clearAll()
            shelf.collectTemporaryFiles([zip], now: now)
            expect(shelf.fileUse(zip) == .undo && FileManager.default.fileExists(atPath: zip.path), "Undo keeps the archive")
            shelf.addItems([other.replacingContent(with: .text("Different"))])
            shelf.clearAll()
            expect(shelf.fileUse(zip) == .history, "History protects temporary archives after Undo changes")
            shelf.collectTemporaryFiles([zip], now: now.addingTimeInterval(301))
            shelf.addItems([ShelfItem(content: .file(zip.url))])
            try shelf.deleteTemporaryFile(zip)
            expect(shelf.fileHistory.isEmpty && !FileManager.default.fileExists(atPath: zip.path) && shelf.items.isEmpty && shelf.restoreLastRemoved()
                && shelf.items.map(\.id) == [other.id], "Erase only matching references including duplicates in Undo")
            let shared = try sample()
            PlupoTemporaryFiles.handedOff(shared.url)
            shelf.collectTemporaryFiles([shared], now: now)
            shelf.collectTemporaryFiles([shared], now: now.addingTimeInterval(299))
            expect(FileManager.default.fileExists(atPath: shared.path), "Retain shared files for five minutes")
            shelf.collectTemporaryFiles([shared], now: now.addingTimeInterval(300))
            expect(!FileManager.default.fileExists(atPath: shared.path), "Expire handoff after five minutes")
            let busy = try sample()
            do {
                let access = ScopedFileAccess([busy.url])
                defer { withExtendedLifetime(access) {} }
                do { try shelf.deleteTemporaryFile(busy); fatalError("Must protect active transfer") } catch {}
                expect(FileManager.default.fileExists(atPath: busy.path), "In-use file is protected")
            }
            shelf.collectTemporaryFiles([busy], now: now)
            expect(!FileManager.default.fileExists(atPath: busy.path), "Immediately clean unused local files")
            let replaced = try sample()
            try Data([4,5]).write(to: replaced.url, options: .atomic)
            do { try shelf.deleteTemporaryFile(replaced); fatalError("Must protect a replaced file") } catch {}
            expect(FileManager.default.fileExists(atPath: replaced.path), "Stale file listings cannot delete replacements")
            try FileManager.default.removeItem(at: replaced.url)
            expect(PlupoTemporaryFiles.TemporaryFile(savedArchive) == nil, "Exclude files outside transfer sessions")
        }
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

        let partialClipboard = NSPasteboard.withUniqueName()
        defer { partialClipboard.releaseGlobally() }
        partialClipboard.setString("Untouched", forType: .string)
        let partialExport = ShelfViewModel()
        partialExport.addItems([ShelfItem(content: .text("First")),
                                ShelfItem(content: .unavailableFile(bookmark: nil, scoped: false, name: "Missing")),
                                ShelfItem(content: .text("Third"))])
        partialExport.selectAll()
        expect(!partialExport.copySelection(to: partialClipboard)
               && partialClipboard.string(forType: .string) == "Untouched"
               && partialExport.dropError?.contains("1 of 3 items") == true,
               "An incomplete copy must report how many cards could not be exported and preserve the clipboard")

        let transferSource = archiveRoot.appendingPathComponent("Transfer.txt")
        let transferTarget = archiveRoot.appendingPathComponent("Transfer destination", isDirectory: true)
        try FileManager.default.createDirectory(at: transferTarget, withIntermediateDirectories: false)
        try Data([1]).write(to: transferSource)
        let identity = ShelfItem.FileIdentity(transferSource)!
        let copy = ShelfFileTransfer(source: transferSource, identity: identity, operation: .copy)
        let copied = try copy.perform(to: transferTarget)
        expect(FileManager.default.fileExists(atPath: copied.path) && FileManager.default.fileExists(atPath: transferSource.path),
               "Copying transfers one file and preserves its original")
        try FileManager.default.moveItem(at: transferSource, to: archiveRoot.appendingPathComponent("OldTransfer.txt"))
        try Data([2]).write(to: transferSource)
        do {
            _ = try copy.perform(to: transferTarget)
            fatalError("A transfer must refuse a replaced source")
        } catch let error as CocoaError {
            expect(error.code == .fileReadNoSuchFile, "Replacement must be rejected before attempting to copy")
        }

        let persistenceRoot = archiveRoot.appendingPathComponent("Persistence")
        try FileManager.default.createDirectory(at: persistenceRoot, withIntermediateDirectories: false)
        let shelfLocation = persistenceRoot.appendingPathComponent("Shelf.plist")
        let defaultsName = "Plupo.PersistenceTests.\(UUID())"
        let prefs = UserDefaults(suiteName: defaultsName)!
        defer { prefs.removePersistentDomain(forName: defaultsName) }
        let iconPreferences = PreferencesStore(defaults: prefs)
        expect(iconPreferences.showMenuBarIcon && !iconPreferences.showDockIcon, "Show only the menu bar icon by default")
        iconPreferences.setMenuBarIconVisible(false)
        expect(!iconPreferences.showMenuBarIcon && iconPreferences.showDockIcon, "Show the Dock when hiding the only menu bar entry")
        let reopenedVisibility = PreferencesStore(defaults: prefs)
        expect(!reopenedVisibility.showMenuBarIcon && reopenedVisibility.showDockIcon, "Restore the Dock-only appearance")
        reopenedVisibility.setDockIconVisible(false)
        expect(reopenedVisibility.showMenuBarIcon && !reopenedVisibility.showDockIcon, "Restore the menu bar when hiding the only Dock entry")
        prefs.set(true, forKey: "saveShelfContentBetweenLaunches")
        try StackRegressionTests.run(at: persistenceRoot.appendingPathComponent("Groups.plist"), defaults: prefs)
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

        let imageLocation = persistenceRoot.appendingPathComponent("Images.plist")
        let imageDirectory = persistenceRoot.appendingPathComponent(".Images.plist.images")
        let imagePrefsName = "Plupo.ImagePersistenceTests.\(UUID())"
        let imagePrefs = UserDefaults(suiteName: imagePrefsName)!
        defer { imagePrefs.removePersistentDomain(forName: imagePrefsName) }
        imagePrefs.set(true, forKey: "saveShelfContentBetweenLaunches")
        let imageShelf = ShelfViewModel()
        let imageStore = ShelfPersistence(model: imageShelf, location: imageLocation, defaults: imagePrefs)
        let savedImage = ShelfItem(content: .image(pngSample, name: "Saved.png"))
        imageShelf.addItems([savedImage])
        imageStore.save()
        let blobs = try FileManager.default.contentsOfDirectory(at: imageDirectory, includingPropertiesForKeys: nil)
        expect(blobs.count == 1, "An opted-in image must be stored separately from the index")
        let blob = blobs[0]
        let stamp = Date(timeIntervalSince1970: 12345)
        try FileManager.default.setAttributes([.modificationDate: stamp], ofItemAtPath: blob.path)
        let beforeBlobAttributes = try FileManager.default.attributesOfItem(atPath: blob.path)
        let indexBeforeLock = try Data(contentsOf: imageLocation)
        imageShelf.toggleLock(for: savedImage)
        let deadline = Date().addingTimeInterval(3)
        var indexAfterLock = indexBeforeLock
        repeat {
            try await Task.sleep(for: .milliseconds(50))
            indexAfterLock = try Data(contentsOf: imageLocation)
        } while indexAfterLock == indexBeforeLock && Date() < deadline
        expect(indexAfterLock != indexBeforeLock, "Background autosave must commit the updated lock flag")
        let afterBlobAttributes = try FileManager.default.attributesOfItem(atPath: blob.path)
        expect(beforeBlobAttributes[.modificationDate] as? Date == afterBlobAttributes[.modificationDate] as? Date
               && beforeBlobAttributes[.systemFileNumber] as? NSNumber == afterBlobAttributes[.systemFileNumber] as? NSNumber,
               "Toggling a lock must not rewrite an unchanged image")
        imageStore.close()
        let reloadedImages = ShelfViewModel()
        let reloadedImageStore = ShelfPersistence(model: reloadedImages, location: imageLocation, defaults: imagePrefs)
        expect(reloadedImages.items.first?.id == savedImage.id && reloadedImages.items.first?.isLocked == true,
               "Reloading an indexed image must preserve its card and lock flag")
        reloadedImageStore.setSaveInlineContent(false)
        expect(!FileManager.default.fileExists(atPath: imageDirectory.path) && reloadedImages.items.count == 1,
               "Opting out must purge image blobs and preserve the session card")
        reloadedImageStore.close()

        let moveShelf = ShelfViewModel()
        let missingSource = persistenceRoot.appendingPathComponent("Disappearing.txt")
        try Data().write(to: missingSource)
        let reference = ShelfViewModel.MoveReference(url: missingSource)!
        try FileManager.default.removeItem(at: missingSource)
        let missingReference = ShelfItem(content: .file(missingSource))
        var unresolved = ShelfItem(content: .file(missingSource))
        unresolved.isLocked = true
        let moved = ShelfItem(content: .file(source))
        let knownReference = ShelfViewModel.MoveReference(url: source)!
        moveShelf.addItems([missingReference, unresolved, moved])
        moveShelf.finishDraggedFileMove(itemIDs: [missingReference.id, unresolved.id, moved.id],
                                      references: [unresolved.id: reference, moved.id: knownReference], keepItems: false)
        expect(moveShelf.items.map(\.id) == [missingReference.id, unresolved.id] && moveShelf.items[1].isLocked,
               "Missing and unresolved references must keep their cards, including locked cards")
        expect(moveShelf.items.allSatisfy { $0.exportURL == nil } && moveShelf.dropError != nil,
               "Unresolved moves must visibly require reconnection")
        expect(moveShelf.restoreLastRemoved(), "A resolved move must put the removed card in history")
        expect(moveShelf.items.last?.id == moved.id && FileManager.default.fileExists(atPath: source.path),
               "Recovering a resolved move must restore its card without moving the file")
        let knownDestination = persistenceRoot.appendingPathComponent("Destination.txt")
        try Data().write(to: knownDestination)
        moveShelf.finishFileMove(destinations: [moved.id: knownDestination], keepItems: true)
        expect(moveShelf.items.last?.exportURL == knownDestination, "A kept move must use the destination supplied by the menu")
        let moveStore = ShelfPersistence(model: moveShelf, location: privacyLocation, defaults: prefs)
        try moveStore.setEnabled(true)
        moveStore.close()
        let reopenedMoves = ShelfViewModel()
        let reopenedMoveStore = ShelfPersistence(model: reopenedMoves, location: privacyLocation, defaults: prefs)
        expect(reopenedMoves.items.count == 3 && reopenedMoves.items.first?.id == missingReference.id
                   && reopenedMoves.items.first?.exportURL == nil,
               "A card without a bookmark must remain reconnectable after restart")
        reopenedMoveStore.close()
        let aliases = ShelfViewModel()
        let originalURL = persistenceRoot.appendingPathComponent("Original.txt")
        try Data("original".utf8).write(to: originalURL)
        let originalCard = ShelfItem(content: .file(originalURL))
        let duplicateCard = ShelfItem(content: .file(originalURL))
        aliases.addItems([originalCard, duplicateCard])
        aliases.removeItem(duplicateCard)
        let renamedURL = try aliases.renameFile(originalCard.id, to: "Renamed.txt")!
        expect(aliases.restoreLastRemoved() && aliases.items.allSatisfy { $0.exportURL == renamedURL },
               "Renaming must update duplicate cards even in removal history")
        try Data("replacement".utf8).write(to: originalURL)
        do {
            _ = try aliases.renameFile(originalCard.id, to: originalURL.lastPathComponent)
            fatalError("Renaming must refuse a destination collision")
        } catch { }
        try FileManager.default.removeItem(at: renamedURL)
        try Data("substitute".utf8).write(to: renamedURL)
        do {
            _ = try aliases.renameFile(originalCard.id, to: "Wrong.txt")
            fatalError("Renaming must refuse a substituted original")
        } catch { }
        expect(aliases.items.allSatisfy { $0.exportURL == nil } && FileManager.default.fileExists(atPath: renamedURL.path),
               "Stale cards must not hand the substitute file to another app")
        let scopeShelf = ShelfViewModel()
        let scopedCard = ShelfItem(content: .file(originalURL))
        let otherCard = ShelfItem(content: .text("Next removal"))
        scopeShelf.addItems([scopedCard, otherCard])
        scopeShelf.removeItem(scopedCard)
        expect(scopeShelf.fileIDsNeedingAccess == [scopedCard.id], "Undo history must retain access to a removed file")
        scopeShelf.removeItem(otherCard)
        expect(scopeShelf.fileIDsNeedingAccess == [scopedCard.id], "File history retains access after Undo changes")
        scopeShelf.clearFileHistory()
        expect(scopeShelf.fileIDsNeedingAccess.isEmpty && scopeShelf.canRestoreLastRemoved, "Clear history releases access without clearing Undo")
        do {
            let history = ShelfViewModel()
            let a = ShelfItem(content: .file(renamedURL))
            let b = ShelfItem(content: .file(savedArchive))
            history.addItems([a,b], asStack: true)
            history.removeItem(a)
            history.removeItem(b)
            history.restoreHistory([a.id,b.id])
            history.restoreHistory([a.id,b.id])
            expect(history.items.map(\.id) == [a.id,b.id] && history.stacks.count == 1 && !history.canRestoreLastRemoved, "Restore once without duplicating cards or Undo")
            history.removeItem(b)
            history.restoreHistory([a.id,b.id])
            expect(history.items.count == 2 && history.stacks.count == 1, "Restore only missing members")
            history.clearAll()
            history.clearFileHistory()
            expect(history.restoreLastRemoved() && history.items.count == 2 && history.fileHistory.isEmpty, "Undo remains independent of cleared history")
            let many = (0..<51).map { _ in ShelfItem(content: .file(savedArchive)) }
            history.addItems(many)
            expect(history.fileHistory.count == 50 && history.fileHistory.first?.id == many[1].id, "Bound history by recency")
        }
        print("Passed \(checks) regression checks")
    }
}
