//
//  WindowManager.swift
//  Plupo
//
//  Created by Antigravity on 06.06.2026.
//

import SwiftUI
import AppKit
import Combine
import UniformTypeIdentifiers

class WindowManager: NSObject {
    static let shared = WindowManager()
    
    let shelfViewModel = ShelfViewModel()
    lazy var savedShelf = ShelfPersistence(model: shelfViewModel)
    
    private var shelfPanel: NSPanel?
    private var dragEdgePanel: NSPanel?
    private var preferencesWindow: NSWindow?
    
    private var windowWidth: CGFloat { shelfViewModel.usesCompactLayout ? 64 : 150 }
    private let windowHeight: CGFloat = 420
    private var isAnimating = false
    private var shelfMoveOffset: NSPoint?
    private let pointerShelfSize: CGFloat = 84
    private var pointerShelfPanel: NSPanel?
    private var needsUpdate = false
    private var visibility = ShelfVisibilityState()
    private var fnShelfVisible = false
    private var fnPointerRequested = false
    private var pointerShelfOpenedByFn = false
    private var subscriptions = Set<AnyCancellable>()
    private var autoHideTask: DispatchWorkItem?
    private var hideGeneration = 0
    
    private override init() {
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
        shelfViewModel.onDropStarted = { [weak self] in self?.cancelAutoHide() }
        shelfViewModel.onDropFinished = { [weak self] in
            guard let self else { return }
            if !self.shelfViewModel.items.isEmpty || self.shelfViewModel.dropError != nil {
                self.showShelfWindow()
            }
        }
        PreferencesStore.shared.$showBehavior.removeDuplicates().sink { [weak self] mode in
            guard let self else { return }
            self.cancelAutoHide()
            self.refreshVisibilityInputs()
            self.dismissPointerShelf()
            self.visibility.apply(mode: mode)
            self.updateShelfPosition()
        }.store(in: &subscriptions)
        PreferencesStore.shared.$position.removeDuplicates()
            .dropFirst().sink { [weak self] _ in
                // Published emits before the new value has been stored.
                DispatchQueue.main.async { self?.updateShelfPosition() }
            }.store(in: &subscriptions)
    }

    private func refreshVisibilityInputs() {
        visibility.itemCount = shelfViewModel.items.count
        visibility.isLoadingDrop = shelfViewModel.isLoadingDrop
        visibility.hasDropError = shelfViewModel.dropError != nil || shelfViewModel.persistenceMessage != nil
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
        !pointerShelfOpenedByFn && (visibility.canAutoHide || (pointerShelfPanel != nil && visibility.dragSources.isEmpty
            && !shelfViewModel.isLoadingDrop))
    }

    func armDragEdge() {
        guard visibility.mode == .dragStarts, PreferencesStore.shared.showNearScreenEdge, !visibility.desiredVisible, !fnShelfVisible, pointerShelfPanel == nil else {
            disarmDragEdge()
            return
        }

        let screen = getActiveScreen()
        let target = getTargetFrame(for: screen, isVisibleState: true)
        let edgeWidth: CGFloat = 24
        let edgeX = PreferencesStore.shared.position == .left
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

    func dragDidBegin(source: String = "monitor", allowAutomaticShow: Bool = true) {
        cancelAutoHide()
        visibility.dragSources.insert(source)
        guard allowAutomaticShow, visibility.mode == .dragStarts,
              !visibility.dragSources.contains("shelf") else { return }
        let prefs = PreferencesStore.shared
        if prefs.showPointerOnDragStart {
            showDropShelfNearPointer()
        } else if prefs.showOnDragStart {
            showShelfWindow()
        }
    }

    func dragDidReachScreenEdge() {
        guard pointerShelfPanel == nil, visibility.mode == .dragStarts,
              PreferencesStore.shared.showNearScreenEdge else { return }
        disarmDragEdge()
        showShelfWindow()
    }

    func dragDidShake() {
        let prefs = PreferencesStore.shared
        guard visibility.mode == .dragStarts else { return }
        if prefs.showNearPointerOnShake {
            showDropShelfNearPointer()
        } else if prefs.showOnShake {
            showShelfWindow()
        }
    }

    func showDropShelfNearPointer(whileHoldingFn: Bool = false) {
        guard pointerShelfPanel == nil else { return }
        guard visibility.mode != .always, !shelfViewModel.isLoadingDrop else {
            if !whileHoldingFn { showShelfWindow() }
            return
        }
        let pointer = NSEvent.mouseLocation
        let visible = getActiveScreen().visibleFrame
        let prefs = PreferencesStore.shared
        let preferredX = pointer.x + CGFloat(prefs.pointerShelfOffsetX) - pointerShelfSize / 2
        let preferredY = pointer.y - CGFloat(prefs.pointerShelfOffsetY) - pointerShelfSize / 2
        let x = max(visible.minX, min(preferredX, visible.maxX - pointerShelfSize))
        let y = max(visible.minY, min(preferredY, visible.maxY - pointerShelfSize))
        let frame = NSRect(x: x, y: y, width: pointerShelfSize, height: pointerShelfSize)
        let panel = makeShelfPanel(frame: frame, isPointerDropTarget: true)
        pointerShelfPanel = panel
        pointerShelfOpenedByFn = whileHoldingFn
        disarmDragEdge()
        cancelAutoHide()
        panel.orderFrontRegardless()
    }

    func dragDidEnd(source: String = "monitor") {
        visibility.dragSources.remove(source)
        scheduleAutoHide()
    }

    @discardableResult
    func addFromClipboard() -> Bool {
        guard shelfViewModel.importClipboard(.general) else { return false }
        showShelfWindow()
        return true
    }

    func addOpenedFiles(_ urls: [URL]) {
        let files = urls.filter(\.isFileURL)
        guard !files.isEmpty else { return }
        shelfViewModel.addItems(files.map { ShelfItem(content: .file($0)) })
        showShelfWindow()
    }

    func addMonitoredItems(_ items: [ShelfItem], asStack: Bool = false) {
        shelfViewModel.addItems(items, asStack: asStack)
        showShelfWindow()
    }

    func addToMonitoredFolderStack(_ items: [ShelfItem], continuing previousIDs: [UUID]) -> [UUID] {
        let members = shelfViewModel.addItemsToFolderStack(items, continuing: previousIDs)
        showShelfWindow()
        return members
    }

    func showShelfWindow() {
        disarmDragEdge()
        if let pointerShelfPanel {
            let frame = pointerShelfPanel.frame
            dismissPointerShelf()
            let sideShelfIsOpen = (visibility.desiredVisible || fnShelfVisible)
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
        pointerShelfPanel?.orderOut(nil)
        pointerShelfPanel = nil
        pointerShelfOpenedByFn = false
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
            panel = sidePanel
        }
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        let content = ShelfView(viewModel: shelfViewModel, isPointerDropTarget: isPointerDropTarget)
            .environmentObject(PreferencesStore.shared)
        let hostingView = NSHostingView(rootView: content)
        hostingView.sizingOptions = []
        panel.contentView = hostingView
        panel.setFrame(frame, display: false)
        return panel
    }

    func setFnShelvesVisible(side: Bool, pointer: Bool) {
        guard fnShelfVisible != side || fnPointerRequested != pointer else { return }
        let pointerChanged = fnPointerRequested != pointer
        fnShelfVisible = side
        fnPointerRequested = pointer
        if side { disarmDragEdge() }
        if pointerChanged {
            if pointer {
                showDropShelfNearPointer(whileHoldingFn: true)
            } else if pointerShelfOpenedByFn {
                dismissPointerShelf()
            }
        }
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
        let prefs = PreferencesStore.shared
        prefs.position = panel.frame.midX < screen.midX ? .left : .right
        prefs.shelfVerticalOffset = panel.frame.midY - screen.midY
    }

    private func updateShelfPosition() {
        guard shelfMoveOffset == nil, pointerShelfPanel == nil else { return }
        if isAnimating {
            needsUpdate = true
            return
        }
        let showPanel = visibility.desiredVisible || fnShelfVisible
        if showPanel && shelfPanel == nil { createShelfPanel() }
        guard let panel = shelfPanel else { return }
        let collapsed = showPanel && shelfViewModel.isCollapsed
        let screen = collapsed ? panel.screen ?? getActiveScreen() : getActiveScreen()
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
        }, completionHandler: {
            self.isAnimating = false
            if self.needsUpdate { self.updateShelfPosition() }
        })
    }

    // Calculates the window frame based on active screen and settings
    private func getTargetFrame(for screen: NSScreen, isVisibleState: Bool, collapsed: Bool = false) -> NSRect {
        let prefs = PreferencesStore.shared
        let screenFrame = screen.visibleFrame
        
        var x: CGFloat = 0
        let y: CGFloat
        
        // Calculate X Position
        if prefs.position == .left {
            if isVisibleState {
                x = screenFrame.minX + 8
            } else {
                x = screenFrame.minX - windowWidth - 20
            }
        } else { // Right
            if isVisibleState {
                x = screenFrame.maxX - windowWidth - 8
            } else {
                x = screenFrame.maxX + 20
            }
        }
        
        if let offset = prefs.shelfVerticalOffset {
            let origin = screenFrame.midY - windowHeight / 2 + offset
            y = max(screenFrame.minY, min(origin, screenFrame.maxY - windowHeight))
        } else {
            switch prefs.legacyAlignment {
            case .top: y = screenFrame.maxY - windowHeight - 20
            case .center: y = screenFrame.midY - windowHeight / 2
            case .bottom: y = screenFrame.minY + 20
            }
        }

        if collapsed {
            let width: CGFloat = 22
            let height: CGFloat = 74
            let edge = prefs.position == .left ? screenFrame.minX : screenFrame.maxX - width
            let center = y + windowHeight / 2
            let origin = max(screenFrame.minY, min(center - height / 2, screenFrame.maxY - height))
            return NSRect(x: edge, y: origin, width: width, height: height)
        }
        return NSRect(x: x, y: y, width: windowWidth, height: windowHeight)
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
            contentRect: NSRect(x: 0, y: 0, width: 450, height: 350),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        
        window.title = "Plupo Preferences"
        window.isReleasedWhenClosed = false
        
        let prefsView = PreferencesView(persistence: savedShelf)
            .environmentObject(PreferencesStore.shared)
        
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

    override var canBecomeKey: Bool { true }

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
            return shelf.copySelection(to: .general) || super.performKeyEquivalent(with: event)
        case "v":
            return shelf.importClipboard(.general) || super.performKeyEquivalent(with: event)
        default:
            return super.performKeyEquivalent(with: event)
        }
    }
}
