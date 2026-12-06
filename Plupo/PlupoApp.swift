import SwiftUI
import AppKit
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
    private var menuShortcutSubscription: AnyCancellable?
    private var shelfPersistenceSubscription: AnyCancellable?
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        PlupoTemporaryFiles.cleanup()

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
                                    accessibilityDescription: issue == nil ? "Plupo" : "Plupo: Saved Shelf Needs Attention")
            button?.toolTip = issue
        }
        ShelfShortcut.shared.start()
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
        WindowManager.shared.addOpenedFiles(urls)
    }

    func applicationWillTerminate(_ notification: Notification) {
        FolderMonitors.shared.stop()
        ScreenshotMonitor.shared.stop()
        savedShelf.close()
        ShelfShortcut.shared.stop()
        DragDetector.shared.stopMonitoring()
        PlupoTemporaryFiles.cleanup()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        savedShelf.save()
        guard let error = savedShelf.writeError else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "The latest shelf changes could not be saved"
        alert.informativeText = error
        alert.addButton(withTitle: "Keep Plupo Open")
        alert.addButton(withTitle: "Quit Anyway")
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem?.button {
            button.image = NSImage(systemSymbolName: "square.and.arrow.down", accessibilityDescription: "Plupo")
            button.addSubview(StatusItemDropView(button: button) { providers in
                WindowManager.shared.shelfViewModel.handleDroppedProviders(providers)
            })
        }
        
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Toggle Shelf", action: #selector(toggleShelf), keyEquivalent: "y"))
        menu.addItem(NSMenuItem(title: "Add from Clipboard", action: #selector(addFromClipboard), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Restore Last Removed", action: #selector(restoreLastRemoved), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Remember Shelf Between Launches", action: #selector(toggleSavedShelf), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Saved Shelf Recovery…", action: #selector(showSavedShelfRecovery), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Install Finder Quick Action…", action: #selector(installFinderQuickAction), keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Preferences...", action: #selector(showPreferences), keyEquivalent: ","))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit Plupo", action: #selector(quitApp), keyEquivalent: "q"))
        
        for item in menu.items where !item.isSeparatorItem { item.target = self }
        statusItem?.menu = menu
        let shortcuts = ShelfShortcut.shared
        menuShortcutSubscription = shortcuts.$menuShortcuts.combineLatest(shortcuts.$disabledMenuShortcuts)
            .sink { [weak menu] overrides, disabled in
                let actions: [(MenuShortcutAction, Selector)] = [
                    (.toggleShelf, #selector(AppDelegate.toggleShelf)),
                    (.preferences, #selector(AppDelegate.showPreferences)),
                    (.quit, #selector(AppDelegate.quitApp))
                ]
                for (action, selector) in actions {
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
            alert.messageText = "No supported items in the clipboard"
            alert.informativeText = "Copy a file, link, image, or plain text and try again."
            alert.runModal()
        }
    }

    @objc private func toggleSavedShelf() {
        if savedShelf.isEnabled && savedShelf.loadResult == .failed {
            let alert = NSAlert()
            alert.messageText = "Remove the unreadable saved shelf?"
            alert.informativeText = "Turning off shelf saving deletes the saved snapshot. Use Saved Shelf Recovery to locate it first."
            alert.addButton(withTitle: "Keep Saved Shelf")
            alert.addButton(withTitle: "Remove Saved Shelf")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        do {
            try savedShelf.setEnabled(!savedShelf.isEnabled)
        } catch {
            let alert = NSAlert()
            alert.messageText = "Could not remove the saved shelf"
            alert.informativeText = "Shelf saving is still enabled."
            alert.runModal()
        }
    }

    private func reviewLegacyShelfContent() {
        guard savedShelf.hasLegacyContent else { return }
        let alert = NSAlert()
        alert.messageText = "Review what Plupo saves"
        alert.informativeText = "An earlier version saved text, web links, images, or screenshots. You can remove these saved copies and keep restoring file cards. You can also review this later in Preferences → General."
        alert.addButton(withTitle: "Review Later")
        alert.addButton(withTitle: "Remove Saved Copies")
        alert.addButton(withTitle: "Keep Saving Content")
        switch alert.runModal() {
        case .alertSecondButtonReturn: savedShelf.setSaveInlineContent(false)
        case .alertThirdButtonReturn: savedShelf.setSaveInlineContent(true)
        default: break
        }
    }

    @objc private func showSavedShelfRecovery() {
        let alert = NSAlert()
        alert.messageText = "Saved Shelf Recovery"
        if savedShelf.loadResult == .failed {
            alert.informativeText = "The original snapshot is still in place. If you have a compatible copy, locate the snapshot in Finder, replace it, then choose Retry."
        } else {
            alert.informativeText = savedShelf.message ?? "You can locate the saved shelf or retry saving."
        }
        alert.addButton(withTitle: "Retry")
        alert.addButton(withTitle: "Show in Finder")
        alert.addButton(withTitle: "Close")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            savedShelf.retry()
            if let message = savedShelf.message {
                let failure = NSAlert()
                failure.messageText = "Shelf recovery needs attention"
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
        let manager = WindowManager.shared
        if manager.shelfViewModel.restoreLastRemoved() { manager.showShelfWindow() }
    }

    @objc func installFinderQuickAction() {
        guard let workflow = Bundle.main.url(forResource: "Add to Plupo", withExtension: "workflow"),
              let installer = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.AutomatorInstaller") else {
            showQuickActionInstallError()
            return
        }
        NSWorkspace.shared.open([workflow], withApplicationAt: installer, configuration: .init()) { _, error in
            guard error != nil else { return }
            Task { @MainActor in self.showQuickActionInstallError() }
        }
    }

    private func showQuickActionInstallError() {
        let alert = NSAlert()
        alert.messageText = "Could not open the Finder Quick Action installer"
        alert.informativeText = "You can still add selected files from Finder using Share → Add to Plupo."
        alert.runModal()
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
