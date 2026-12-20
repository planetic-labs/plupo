//
//  WindowManager.swift
//  Plupo
//
//  Created by Antigravity on 06.06.2026.
//

import SwiftUI
import AppKit
import Carbon
import Combine
import UniformTypeIdentifiers

class WindowManager: NSObject {
    static let shared = WindowManager()
    
    private let preferences: PreferencesStore
    let shelfViewModel = ShelfViewModel()
    lazy var savedShelf = ShelfPersistence(model: shelfViewModel)
    
    private var shelfPanel: NSPanel?
    private var dragEdgePanel: NSPanel?
    private var preferencesWindow: NSWindow?
    
    private let windowWidth: CGFloat = 150
    private let windowHeight: CGFloat = 420
    private var isAnimating = false
    private var shelfMoveOffset: NSPoint?
    private let pointerShelfSize: CGFloat = 84
    private var pointerShelfPanel: NSPanel?
    private var actionPanel: NSPanel?
    private var needsUpdate = false
    private var visibility = ShelfVisibilityState()
    private var subscriptions = Set<AnyCancellable>()
    private var autoHideTask: DispatchWorkItem?
    private var hideGeneration = 0
    
    init(preferences: PreferencesStore = .shared) {
        self.preferences = preferences
        super.init()
        setupPreferencesObserver()
    }
    
    private func setupPreferencesObserver() {
        shelfViewModel.onItemsChanged = { [weak self] in
            guard let self else { return }
            if self.shelfViewModel.items.isEmpty { self.shelfViewModel.isCollapsed = false }
            self.updateShelfPosition()
            self.scheduleAutoHide()
        }
        preferences.$concurrentActions.sink { [weak self] in self?.shelfViewModel.operations.limit = $0 }
            .store(in: &subscriptions)
        shelfViewModel.operations.reveal = { [weak self] in
            guard let self else { return }
            self.shelfViewModel.isCollapsed = false
            self.showShelfWindow()
        }
        shelfViewModel.onDropStarted = { [weak self] in self?.cancelAutoHide() }
        shelfViewModel.onDropFinished = { [weak self] in
            guard let self else { return }
            if !self.shelfViewModel.items.isEmpty || self.shelfViewModel.dropError != nil {
                self.showShelfWindow()
            }
        }
        preferences.$showBehavior.removeDuplicates().sink { [weak self] mode in
            guard let self else { return }
            self.cancelAutoHide()
            self.refreshVisibilityInputs()
            self.dismissPointerShelf()
            self.visibility.apply(mode: mode)
            self.updateShelfPosition()
        }.store(in: &subscriptions)
        preferences.$position.removeDuplicates()
            .dropFirst().sink { [weak self] _ in
                // Published emits before the new value has been stored.
                DispatchQueue.main.async { [weak self] in self?.updateShelfPosition() }
            }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let presentation = self.visibility.pointerPresentation
                    self.dismissPointerShelf()
                    self.disarmDragEdge()
                    if presentation == .holdingFn {
                        self.showDropShelfNearPointer(whileHoldingFn: true)
                    } else if presentation == .dragging && !self.visibility.dragSources.isEmpty {
                        self.showDropShelfNearPointer()
                    }
                    self.updateShelfPosition()
                }
            }.store(in: &subscriptions)
    }

    private func refreshVisibilityInputs() {
        visibility.itemCount = shelfViewModel.items.count
        visibility.isLoadingDrop = shelfViewModel.isLoadingDrop
        visibility.hasDropError = !shelfViewModel.operations.cards.isEmpty || shelfViewModel.dropError != nil || shelfViewModel.persistenceMessage != nil
    }

    private func cancelAutoHide() {
        hideGeneration += 1
        autoHideTask?.cancel()
        autoHideTask = nil
    }

    private func scheduleAutoHide() {
        cancelAutoHide()
        refreshVisibilityInputs()
        guard canAutoHideShelf else { return }
        let generation = hideGeneration
        let task = DispatchWorkItem { [weak self] in
            guard let self, generation == self.hideGeneration else { return }
            self.refreshVisibilityInputs()
            guard self.canAutoHideShelf else { return }
            if self.pointerShelfPanel != nil && !self.visibility.canAutoHide {
                self.dismissPointerShelf()
                self.updateShelfPosition()
            } else {
                self.hideShelfWindow()
            }
        }
        autoHideTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: task)
    }

    private var canAutoHideShelf: Bool {
        visibility.shouldAutoHide
    }

    func armDragEdge() {
        guard visibility.mode == .dragStarts, preferences.showNearScreenEdge, !visibility.showsSideShelf, pointerShelfPanel == nil else {
            disarmDragEdge()
            return
        }

        let screen = getActiveScreen()
        let target = getTargetFrame(for: screen, isVisibleState: true)
        let edgeWidth: CGFloat = 24
        let edgeX = preferences.position == .left
            ? screen.visibleFrame.minX : screen.visibleFrame.maxX - edgeWidth
        let frame = NSRect(x: edgeX, y: target.minY, width: edgeWidth, height: target.height)

        let panel = dragEdgePanel ?? makeDragEdgePanel()
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    func disarmDragEdge() {
        guard let panel = dragEdgePanel, panel.isVisible else { return }
        panel.orderOut(nil)
    }

    private func makeDragEdgePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.hasShadow = false
        panel.backgroundColor = NSColor.black.withAlphaComponent(0.01)
        let destination = DragEdgeView()
        destination.registerForDraggedTypes([.fileURL, .URL, .string, .tiff, .png,
                                             NSPasteboard.PasteboardType(UTType.item.identifier)])
        panel.contentView = destination
        dragEdgePanel = panel
        return panel
    }

    func dragDidBegin(source: ShelfVisibilityState.DragSource = .monitor, allowAutomaticShow: Bool = true) {
        cancelAutoHide()
        visibility.dragSources.insert(source)
        guard allowAutomaticShow, visibility.mode == .dragStarts,
              !visibility.dragSources.contains(.shelf) else { return }
        let prefs = preferences
        if prefs.showPointerOnDragStart {
            showDropShelfNearPointer()
        } else if prefs.showOnDragStart {
            showShelfWindow()
        }
    }

    func dragDidReachScreenEdge() {
        guard pointerShelfPanel == nil, visibility.mode == .dragStarts,
              preferences.showNearScreenEdge else { return }
        disarmDragEdge()
        showShelfWindow()
    }

    func dragDidShake() {
        let prefs = preferences
        guard visibility.mode == .dragStarts else { return }
        if prefs.showNearPointerOnShake {
            showDropShelfNearPointer()
        } else if prefs.showOnShake {
            showShelfWindow()
        }
    }

    func showDropShelfNearPointer(whileHoldingFn: Bool = false) {
        guard pointerShelfPanel == nil else { return }
        guard visibility.mode != .always else {
            if !whileHoldingFn { showShelfWindow() }
            return
        }
        let pointer = NSEvent.mouseLocation
        let visible = getActiveScreen().visibleFrame
        let prefs = preferences
        let frame = ShelfGeometry.pointerFrame(in: visible, pointer: pointer, size: pointerShelfSize,
                                               horizontalOffset: CGFloat(prefs.pointerShelfOffsetX),
                                               downwardOffset: CGFloat(prefs.pointerShelfOffsetY))
        let panel = makeShelfPanel(frame: frame, isPointerDropTarget: true)
        pointerShelfPanel = panel
        visibility.pointerPresentation = whileHoldingFn ? .holdingFn : .dragging
        disarmDragEdge()
        cancelAutoHide()
        panel.orderFrontRegardless()
        if prefs.showQuickActions {
            let strip = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            strip.level = panel.level
            strip.collectionBehavior = panel.collectionBehavior
            strip.isOpaque = false
            strip.backgroundColor = .clear
            strip.hasShadow = true
            actionPanel = strip
            displayActions(anchor: frame, screen: visible, expanded: false)
            strip.orderFrontRegardless()
        }
    }

    private func displayActions(anchor: CGRect, screen: CGRect, expanded: Bool) {
        guard let strip = actionPanel else { return }
        let actions = expanded ? QuickAction.available() : []
        let (frame, above) = QuickActionPanel.frame(anchor: anchor, screen: screen, count: actions.count)
        let offered = expanded ? NSPasteboard(name: .drag).pasteboardItems?.map { $0.types } ?? [] : []
        let view = QuickActionPanel(actions: actions, offeredTypes: offered, above: above, expanded: expanded, expand: { [weak self, weak strip] in
            guard let self, self.actionPanel === strip else { return }
            self.displayActions(anchor: anchor, screen: screen, expanded: true)
        }, drop: { [weak self] action, providers in
            guard let self else { return false }
            self.dismissPointerShelf()
            return self.shelfViewModel.enqueueDrop(providers, action: action)
        })
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        strip.contentView = host
        strip.setFrame(frame, display: true)
    }

    func dragDidEnd(source: ShelfVisibilityState.DragSource = .monitor) {
        visibility.dragSources.remove(source)
        scheduleAutoHide()
    }

    func restoreLastRemoved() {
        if shelfViewModel.restoreLastRemoved() { showShelfWindow() }
    }

    @discardableResult
    func addFromClipboard() -> Bool {
        guard shelfViewModel.importClipboard(.general) else { return false }
        showShelfWindow()
        return true
    }

    func addOpenedDocuments(_ urls: [URL]) {
        var documents: [URL] = []
        var failedPDFs: [String] = []
        // Capture print spool files during the open event, before the print system cleans them up.
        for url in urls {
            guard PlupoTemporaryFiles.isPrintSpoolPDF(url) else {
                documents.append(url)
                continue
            }
            do {
                documents.append(try PlupoTemporaryFiles.retainPrintedPDF(url))
            } catch {
                failedPDFs.append(url.lastPathComponent)
            }
        }
        addOpenedFiles(documents)
        if !failedPDFs.isEmpty {
            let names = failedPDFs.joined(separator: ", ")
            shelfViewModel.reportDropError(String(localized: "integrations.pdf.importError", defaultValue: "Could not import print PDF: \(names)"))
            showShelfWindow()
        }
    }

    func addOpenedFiles(_ urls: [URL]) {
        let files = urls.filter(ShelfItem.isLocalFileURL)
        guard !files.isEmpty else { return }
        shelfViewModel.addItems(files.map { ShelfItem(content: .file($0)) })
        showShelfWindow()
    }

    func addMonitoredItems(_ items: [ShelfItem], asStack: Bool = false) {
        shelfViewModel.addItems(items, asStack: asStack)
        showShelfWindow()
    }

    func addToMonitoredFolderStack(_ items: [ShelfItem], continuing previousID: UUID?) -> UUID {
        let id = shelfViewModel.addItemsToFolderStack(items, continuing: previousID)
        showShelfWindow()
        return id
    }

    func showShelfWindow() {
        disarmDragEdge()
        if let pointerShelfPanel {
            let frame = pointerShelfPanel.frame
            dismissPointerShelf()
            let sideShelfIsOpen = visibility.showsSideShelf
                && shelfPanel?.isVisible == true && (shelfPanel?.alphaValue ?? 0) > 0
            if !sideShelfIsOpen {
                if shelfPanel == nil { createShelfPanel() }
                if let shelfPanel {
                    shelfPanel.setFrame(frame, display: true)
                    shelfPanel.alphaValue = 1
                    shelfPanel.orderFrontRegardless()
                }
            }
        }
        cancelAutoHide()
        visibility.desiredVisible = true
        updateShelfPosition()
    }

    func hideShelfWindow() {
        dismissPointerShelf()
        cancelAutoHide()
        visibility.desiredVisible = false
        shelfViewModel.isCollapsed = false
        updateShelfPosition()
    }

    func toggleShelfWindow() {
        if shelfViewModel.isCollapsed {
            expandShelf()
            return
        }
        visibility.desiredVisible ? hideShelfWindow() : showShelfWindow()
    }

    func minimizeShelf() {
        guard !shelfViewModel.items.isEmpty else {
            hideShelfWindow()
            return
        }
        disarmDragEdge()
        visibility.desiredVisible = true
        shelfViewModel.isCollapsed = true
        updateShelfPosition()
    }

    func expandShelf() {
        shelfViewModel.isCollapsed = false
        updateShelfPosition()
    }

    private func dismissPointerShelf() {
        actionPanel?.orderOut(nil)
        actionPanel = nil
        pointerShelfPanel?.orderOut(nil)
        pointerShelfPanel = nil
        visibility.pointerPresentation = .hidden
    }

    private func createShelfPanel() {
        let frame = getTargetFrame(for: getActiveScreen(), isVisibleState: false)
        let panel = makeShelfPanel(frame: frame, isPointerDropTarget: false)
        panel.alphaValue = 0
        shelfPanel = panel
        panel.orderFrontRegardless()
    }

    private func makeShelfPanel(frame: NSRect, isPointerDropTarget: Bool) -> NSPanel {
        let style: NSWindow.StyleMask = [.borderless, .nonactivatingPanel]
        let panel: NSPanel
        if isPointerDropTarget {
            panel = NSPanel(contentRect: frame, styleMask: style, backing: .buffered, defer: false)
        } else {
            let sidePanel = ShelfKeyboardPanel(contentRect: frame, styleMask: style, backing: .buffered, defer: false)
            sidePanel.shelf = shelfViewModel
            sidePanel.preferences = preferences
            panel = sidePanel
        }
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        let content = ShelfView(viewModel: shelfViewModel, isPointerDropTarget: isPointerDropTarget)
            .environmentObject(preferences)
        let hostingView = NSHostingView(rootView: content)
        hostingView.sizingOptions = []
        panel.contentView = hostingView
        panel.setFrame(frame, display: false)
        return panel
    }

    func setFnShelvesVisible(side: Bool, pointer: Bool) {
        guard visibility.sideRequestedByFn != side || visibility.pointerRequestedByFn != pointer else { return }
        let change = visibility.setFnRequests(side: side, pointer: pointer)
        if side { disarmDragEdge() }
        switch change {
        case .none: break
        case .show: showDropShelfNearPointer(whileHoldingFn: true)
        case .dismiss: dismissPointerShelf()
        }
        updateShelfPosition()
    }

    func toggleShelfDetails() {
        shelfViewModel.showsShelfDetails.toggle()
        updateShelfPosition()
    }

    func moveShelfWithPointer() {
        guard let panel = shelfPanel, !isAnimating else { return }
        let pointer = NSEvent.mouseLocation
        let offset = shelfMoveOffset ?? NSPoint(x: pointer.x - panel.frame.minX,
                                                y: pointer.y - panel.frame.minY)
        shelfMoveOffset = offset
        panel.setFrameOrigin(NSPoint(x: pointer.x - offset.x, y: pointer.y - offset.y))
    }

    func finishMovingShelf() {
        guard shelfMoveOffset != nil, let panel = shelfPanel else { return }
        defer {
            shelfMoveOffset = nil
            updateShelfPosition()
        }

        moveShelfWithPointer()
        let screen = getActiveScreen().visibleFrame
        let prefs = preferences
        prefs.position = panel.frame.midX < screen.midX ? .left : .right
        prefs.shelfVerticalOffset = panel.frame.midY - screen.midY
    }

    private func updateShelfPosition() {
        guard shelfMoveOffset == nil, pointerShelfPanel == nil else { return }
        if isAnimating {
            needsUpdate = true
            return
        }
        let showPanel = visibility.showsSideShelf
        if showPanel && shelfPanel == nil { createShelfPanel() }
        guard let panel = shelfPanel else { return }
        let collapsed = showPanel && shelfViewModel.isCollapsed
        let screen = (showPanel && panel.isVisible && panel.alphaValue > 0 ? panel.screen : nil) ?? getActiveScreen()
        let target = getTargetFrame(for: screen, isVisibleState: showPanel, collapsed: collapsed)
        if showPanel && !panel.isVisible { panel.orderFrontRegardless() }
        if (!showPanel || collapsed) && panel.isKeyWindow { panel.resignKey() }
        let alpha: CGFloat = showPanel ? 1 : 0
        guard panel.frame != target || panel.alphaValue != alpha else { return }
        isAnimating = true
        needsUpdate = false
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.25
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(target, display: true)
            panel.animator().alphaValue = alpha
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isAnimating = false
                if self.needsUpdate { self.updateShelfPosition() }
            }
        })
    }

    private func getTargetFrame(for screen: NSScreen, isVisibleState: Bool, collapsed: Bool = false) -> NSRect {
        let prefs = preferences
        let area = screen.visibleFrame
        let size = shelfViewModel.showsShelfDetails
            ? CGSize(width: min(390, max(1, area.width - 16)),
                     height: min(520, max(1, area.height - 40)))
            : CGSize(width: windowWidth, height: windowHeight)
        return ShelfGeometry.sideFrame(in: area, position: prefs.position, size: size,
                                       offset: prefs.shelfVerticalOffset, legacyAlignment: prefs.legacyAlignment,
                                       visible: isVisibleState, collapsed: collapsed)
    }

    private func getActiveScreen() -> NSScreen {
        let mouseLocation = NSEvent.mouseLocation
        
        // 1. Try to find the screen that directly contains the mouse cursor
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) }) {
            return screen
        }
        
        // 2. If the mouse is slightly outside of all screens (e.g. during a drag near boundaries),
        // find the screen that is closest to the mouse cursor.
        if let closestScreen = NSScreen.screens.min(by: { 
            let dist0 = distance(from: mouseLocation, to: $0.frame)
            let dist1 = distance(from: mouseLocation, to: $1.frame)
            return dist0 < dist1
        }) {
            return closestScreen
        }
        
        // 3. Absolute fallbacks
        return NSScreen.main
            ?? NSScreen.screens.first
            ?? NSScreen()
    }
    
    private func distance(from point: NSPoint, to rect: NSRect) -> CGFloat {
        let dx = max(0, max(rect.minX - point.x, point.x - rect.maxX))
        let dy = max(0, max(rect.minY - point.y, point.y - rect.maxY))
        return sqrt(dx * dx + dy * dy)
    }
    
    // MARK: - Preferences Window management
    
    func showPreferencesWindow() {
        if preferencesWindow == nil {
            createPreferencesWindow()
        }
        
        preferencesWindow?.center()
        preferencesWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    
    private func createPreferencesWindow() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 580),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        
        window.contentMinSize = NSSize(width: 740, height: 490)
        window.title = String(localized: "settings.title", defaultValue: "Plupo Preferences")
        window.isReleasedWhenClosed = false
        
        let prefsView = PreferencesView(persistence: savedShelf)
            .environmentObject(preferences)
        
        window.contentView = NSHostingView(rootView: prefsView)
        self.preferencesWindow = window
    }
}

private final class DragEdgeView: NSView {
    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        // Wait until AppKit finishes dispatching the entry before replacing the destination.
        DispatchQueue.main.async {
            guard NSEvent.pressedMouseButtons & 1 != 0 else { return }
            DragDetector.shared.reachedScreenEdge()
        }
        return []
    }
}

private final class ShelfKeyboardPanel: NSPanel {
    weak var shelf: ShelfViewModel?
    weak var preferences: PreferencesStore?

    override var canBecomeKey: Bool { true }

    override func keyDown(with event: NSEvent) {
        guard isKeyWindow, alphaValue > 0, let shelf, !shelf.isCollapsed,
              event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else {
            super.keyDown(with: event)
            return
        }
        let rows = shelf.displayRows(sortedBy: preferences?.shelfSortOrder ?? .oldestFirst)
        guard !rows.isEmpty else { super.keyDown(with: event); return }
        let current = rows.firstIndex { row in
            row.id == shelf.keyboardRowID && (row.header != nil || shelf.selectedIDs.contains(row.item.id))
        } ?? rows.firstIndex { shelf.selectedIDs.contains($0.item.id) }
        switch Int(event.keyCode) {
        case kVK_UpArrow, kVK_DownArrow:
            let next = current.map { $0 + (Int(event.keyCode) == kVK_UpArrow ? -1 : 1) }
                ?? (Int(event.keyCode) == kVK_UpArrow ? rows.count - 1 : 0)
            shelf.focusKeyboardRow(rows[min(max(next, 0), rows.count - 1)])
        case kVK_LeftArrow, kVK_RightArrow:
            guard let current, let group = rows[current].header ?? shelf.stack(for: rows[current].item)
            else { super.keyDown(with: event); return }
            if shelf.expandedStacks.contains(group.id) == (Int(event.keyCode) == kVK_LeftArrow) {
                if let header = rows.first(where: { $0.id == group.id }) { shelf.focusKeyboardRow(header) }
                shelf.toggleStack(group.id)
            }
        case kVK_Space:
            guard let current else { super.keyDown(with: event); return }
            PreviewController.shared.show(rows[current].item)
        case kVK_Delete, kVK_ForwardDelete:
            shelf.removeSelection()
        default:
            super.keyDown(with: event)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isKeyWindow, alphaValue > 0, let shelf, !shelf.isCollapsed,
              event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command else {
            return super.performKeyEquivalent(with: event)
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "a":
            shelf.selectAll()
            return true
        case "c":
            guard !shelf.selectedIDs.isEmpty else { return super.performKeyEquivalent(with: event) }
            shelf.copySelection(to: .general)
            return true
        case "l":
            guard let first = shelf.items.first(where: { shelf.selectedIDs.contains($0.id) }) else { return false }
            shelf.setSelectionLocked(!first.isLocked)
            return true
        case "v":
            return shelf.importClipboard(.general) || super.performKeyEquivalent(with: event)
        default:
            return super.performKeyEquivalent(with: event)
        }
    }
}
