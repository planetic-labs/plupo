import SwiftUI
import AppKit
import ImageIO
import Combine

@main
struct PlupoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    
    var body: some Scene {
        // We don't use the default WindowGroup scene because we manage our windows customly
        // via WindowManager (NSPanel for Shelf, NSWindow for Preferences).
        // Settings scene keeps Xcode happy and prevents default window spawn.
        Settings {
            EmptyView()
        }
    }
}

class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    var statusItem: NSStatusItem?
    private var savedShelf: ShelfPersistence { WindowManager.shared.savedShelf }
    private let shelfMenu = ShelfStatusMenu()
    private var menuShortcutSubscription: AnyCancellable?
    private var shelfPersistenceSubscription: AnyCancellable?
    
    private var trashLocationTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        PlupoTemporaryFiles.cleanupExpiredSessions()

        // Set app as accessory (hides from Dock, acts as background agent)
        NSApp.setActivationPolicy(.accessory)
        
        // Start monitoring system drag events
        DragDetector.shared.startMonitoring()
        
        // Setup Menu Bar Icon
        setupStatusItem()
        
        // Initialize visibility subscriptions, including the saved mode.
        let manager = WindowManager.shared
        _ = savedShelf
        shelfPersistenceSubscription = manager.shelfViewModel.$persistenceMessage.removeDuplicates().sink { [weak self] issue in
            let button = self?.statusItem?.button
            button?.image = NSImage(systemSymbolName: issue == nil ? "square.and.arrow.down" : "exclamationmark.triangle",
                                    accessibilityDescription: issue == nil ? "Plupo" : String(localized: "persistence.attention", defaultValue: "Plupo: Saved Shelf Needs Attention"))
            button?.toolTip = issue
        }
        ShelfShortcut.shared.start()
        ClipboardHistory.shared.start()
        trashLocationTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            MainActor.assumeIsolated {
                let model = WindowManager.shared.shelfViewModel
                model.refreshTrashLocations()
                model.checkTemporaryFiles()
            }
        }
        trashLocationTimer?.tolerance = 0.5
        ScreenshotMonitor.shared.onLatestScreenshot = { latest in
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
        }
        ScreenshotMonitor.shared.restore()
        FolderMonitors.shared.restore()
        UpdateChecker.shared.start()
        if savedShelf.hasLegacyContent && !UserDefaults.standard.bool(forKey: "shownSavedShelfPrivacyReview") {
            UserDefaults.standard.set(true, forKey: "shownSavedShelfPrivacyReview")
            DispatchQueue.main.async { [weak self] in self?.reviewLegacyShelfContent() }
        }
    }
    
    func application(_ application: NSApplication, open urls: [URL]) {
        _ = savedShelf
        WindowManager.shared.addOpenedDocuments(urls)
    }

    func applicationWillTerminate(_ notification: Notification) {
        trashLocationTimer?.invalidate()
        FolderMonitors.shared.stop()
        ScreenshotMonitor.shared.stop()
        savedShelf.close()
        ShelfShortcut.shared.stop()
        DragDetector.shared.stopMonitoring()
        PlupoTemporaryFiles.finishSession()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if WindowManager.shared.shelfViewModel.fileTransferStatus != nil {
            let alert = NSAlert()
            alert.messageText = String(localized: "quit.transfer.title", defaultValue: "Plupo is transferring files")
            alert.informativeText = String(localized: "quit.transfer.help", defaultValue: "Wait for the transfer to finish or cancel the remaining files on the shelf before quitting.")
            alert.runModal()
            return .terminateCancel
        }
        savedShelf.save()
        guard let error = savedShelf.writeError else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = String(localized: "quit.saveError", defaultValue: "The latest shelf changes could not be saved")
        alert.informativeText = error
        alert.addButton(withTitle: String(localized: "quit.stay", defaultValue: "Keep Plupo Open"))
        alert.addButton(withTitle: String(localized: "quit.confirm", defaultValue: "Quit Anyway"))
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem?.button {
            button.image = NSImage(systemSymbolName: "square.and.arrow.down", accessibilityDescription: "Plupo")
            button.addSubview(StatusItemDropView(button: button) { providers, count in
                WindowManager.shared.shelfViewModel.handleDroppedProviders(providers, originalCount: count)
            })
        }
        
        let menu = NSMenu()
        func addShortcutItem(_ action: MenuShortcutAction) {
            menu.addItem(NSMenuItem(title: action.menuTitle, action: action.selector, keyEquivalent: action.defaultKey))
        }
        addShortcutItem(.toggleShelf)
        menu.addItem(NSMenuItem(title: String(localized: "clipboard.add", defaultValue: "Add from Clipboard"), action: #selector(addFromClipboard), keyEquivalent: ""))
        let historyItem = NSMenuItem(title: String(localized: "clipboard.history.title", defaultValue: "Clipboard History"), action: nil, keyEquivalent: "")
        let historyMenu = NSMenu(title: String(localized: "clipboard.history.title", defaultValue: "Clipboard History"))
        historyMenu.delegate = ClipboardHistory.shared
        historyItem.submenu = historyMenu
        menu.addItem(historyItem)
        menu.addItem(NSMenuItem(title: String(localized: "shelf.restore", defaultValue: "Restore Last Removed"), action: #selector(restoreLastRemoved), keyEquivalent: ""))
        let anchor = NSMenuItem.separator()
        menu.addItem(anchor)
        shelfMenu.anchor = anchor
        menu.delegate = shelfMenu
        menu.addItem(NSMenuItem(title: String(localized: "persistence.remember", defaultValue: "Remember Shelf Between Launches"), action: #selector(toggleSavedShelf), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: String(localized: "persistence.recovery.action", defaultValue: "Saved Shelf Recovery…"), action: #selector(showSavedShelfRecovery), keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        if let version = UpdateChecker.shared.installedVersion {
            menu.addItem(.sectionHeader(title: String(localized: "status.version", defaultValue: "Version \(version)")))
        }
        menu.addItem(NSMenuItem(title: String(localized: "updates.check", defaultValue: "Check for Updates…"), action: #selector(checkForUpdates), keyEquivalent: ""))
        addShortcutItem(.preferences)
        menu.addItem(NSMenuItem.separator())
        addShortcutItem(.quit)
        
        for item in menu.items where !item.isSeparatorItem && !item.isSectionHeader { item.target = self }
        statusItem?.menu = menu
        let shortcuts = ShelfShortcut.shared
        menuShortcutSubscription = shortcuts.$menuShortcuts.combineLatest(shortcuts.$disabledMenuShortcuts)
            .sink { [weak menu] overrides, disabled in
                for action in MenuShortcutAction.allCases {
                    let selector = action.selector
                    guard let item = menu?.items.first(where: { $0.action == selector }) else { continue }
                    let custom = overrides[action.rawValue]
                    item.keyEquivalent = disabled.contains(action.rawValue) ? "" : (custom?.character ?? action.defaultKey)
                    item.keyEquivalentModifierMask = custom?.appKitModifiers ?? .command
                    let alternateTag = 100 + (MenuShortcutAction.allCases.firstIndex(of: action) ?? 0)
                    if let alternate = overrides[action.alternateKey] {
                        let alternateItem = menu?.item(withTag: alternateTag)
                            ?? NSMenuItem(title: item.title, action: selector, keyEquivalent: "")
                        alternateItem.target = item.target
                        alternateItem.tag = alternateTag
                        alternateItem.isHidden = true
                        alternateItem.allowsKeyEquivalentWhenHidden = true
                        alternateItem.keyEquivalent = alternate.character
                        alternateItem.keyEquivalentModifierMask = alternate.appKitModifiers
                        if alternateItem.menu == nil { menu?.addItem(alternateItem) }
                    } else if let alternateItem = menu?.item(withTag: alternateTag) {
                        menu?.removeItem(alternateItem)
                    }
                }
            }
    }
    
    @objc func toggleShelf() {
        WindowManager.shared.toggleShelfWindow()
    }
    
    @objc func addFromClipboard() {
        if !WindowManager.shared.addFromClipboard() {
            let alert = NSAlert()
            alert.messageText = String(localized: "clipboard.empty.title", defaultValue: "No supported items in the clipboard")
            alert.informativeText = String(localized: "clipboard.empty.help", defaultValue: "Copy a file, link, image, or plain text and try again.")
            alert.runModal()
        }
    }

    @objc private func toggleSavedShelf() {
        if savedShelf.isEnabled && savedShelf.loadResult == .failed {
            let alert = NSAlert()
            alert.messageText = String(localized: "persistence.removeUnreadable", defaultValue: "Remove the unreadable saved shelf?")
            alert.informativeText = String(localized: "persistence.removeUnreadableHelp", defaultValue: "Turning off shelf saving deletes the saved snapshot. Use Saved Shelf Recovery to locate it first.")
            alert.addButton(withTitle: String(localized: "persistence.keepSnapshot", defaultValue: "Keep Saved Shelf"))
            alert.addButton(withTitle: String(localized: "persistence.removeSnapshot", defaultValue: "Remove Saved Shelf"))
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        do {
            try savedShelf.setEnabled(!savedShelf.isEnabled)
        } catch {
            let alert = NSAlert()
            alert.messageText = String(localized: "persistence.error.remove", defaultValue: "Could not remove the saved shelf")
            alert.informativeText = String(localized: "persistence.stillEnabled", defaultValue: "Shelf saving is still enabled.")
            alert.runModal()
        }
    }

    private func reviewLegacyShelfContent() {
        guard savedShelf.hasLegacyContent else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "privacy.migration.title", defaultValue: "Review what Plupo saves")
        alert.informativeText = String(localized: "privacy.migration.description", defaultValue: "An earlier version saved text, web links, images, or screenshots. You can remove these saved copies and keep restoring file cards. You can also review this later in Preferences → General.")
        alert.addButton(withTitle: String(localized: "privacy.migration.defer", defaultValue: "Review Later"))
        alert.addButton(withTitle: String(localized: "privacy.migration.remove", defaultValue: "Remove Saved Copies"))
        alert.addButton(withTitle: String(localized: "privacy.migration.keep", defaultValue: "Keep Saving Content"))
        switch alert.runModal() {
        case .alertSecondButtonReturn: savedShelf.setSaveInlineContent(false)
        case .alertThirdButtonReturn: savedShelf.setSaveInlineContent(true)
        default: break
        }
    }

    @objc private func showSavedShelfRecovery() {
        let alert = NSAlert()
        alert.messageText = String(localized: "persistence.recovery.title", defaultValue: "Saved Shelf Recovery")
        if savedShelf.loadResult == .failed {
            alert.informativeText = String(localized: "persistence.recovery.instructions", defaultValue: "The original snapshot is still in place. If you have a compatible copy, locate the snapshot in Finder, replace it, then choose Retry.")
        } else {
            alert.informativeText = savedShelf.message ?? String(localized: "persistence.recovery.help", defaultValue: "You can locate the saved shelf or retry saving.")
        }
        alert.addButton(withTitle: String(localized: "common.retry", defaultValue: "Retry"))
        alert.addButton(withTitle: String(localized: "files.reveal", defaultValue: "Show in Finder"))
        alert.addButton(withTitle: String(localized: "common.close", defaultValue: "Close"))
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            savedShelf.retry()
            if let message = savedShelf.message {
                let failure = NSAlert()
                failure.messageText = String(localized: "persistence.recovery.error", defaultValue: "Shelf recovery needs attention")
                failure.informativeText = message
                failure.runModal()
            }
        case .alertSecondButtonReturn:
            NSWorkspace.shared.activateFileViewerSelecting([savedShelf.location])
        default:
            break
        }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(toggleSavedShelf) {
            menuItem.state = savedShelf.isEnabled ? .on : .off
        }
        if menuItem.action == #selector(restoreLastRemoved) {
            return WindowManager.shared.shelfViewModel.canRestoreLastRemoved
        }
        return true
    }

    @objc func restoreLastRemoved() {
        WindowManager.shared.restoreLastRemoved()
    }

    @objc func showPreferences() {
        WindowManager.shared.showPreferencesWindow()
    }
    
    @objc func checkForUpdates() {
        UpdateChecker.shared.check()
    }

    @objc func quitApp() {
        NSApp.terminate(nil)
    }
}

private extension MenuShortcutAction {
    var menuTitle: String { self == .preferences ? String(localized: "settings.menu", defaultValue: "Preferences…") : localizedTitle }

    var selector: Selector {
        switch self {
        case .toggleShelf: return #selector(AppDelegate.toggleShelf)
        case .preferences: return #selector(AppDelegate.showPreferences)
        case .quit: return #selector(AppDelegate.quitApp)
        }
    }
}
