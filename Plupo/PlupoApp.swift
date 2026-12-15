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
            MainActor.assumeIsolated { WindowManager.shared.shelfViewModel.refreshTrashLocations() }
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
        menu.addItem(NSMenuItem(title: String(localized: "persistence.remember", defaultValue: "Remember Shelf Between Launches"), action: #selector(toggleSavedShelf), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: String(localized: "persistence.recovery.action", defaultValue: "Saved Shelf Recovery…"), action: #selector(showSavedShelfRecovery), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: String(localized: "integrations.finder.install", defaultValue: "Install Finder Quick Action…"), action: #selector(installFinderQuickAction), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: String(localized: "integrations.mail.install", defaultValue: "Install Mail Attachments Quick Action…"),
                                action: #selector(installMailAttachmentsQuickAction), keyEquivalent: ""))
        let alfredWorkflow = NSMenuItem(title: String(localized: "integrations.alfred.install", defaultValue: "Install Alfred Workflow…"),
                                        action: #selector(installAlfredWorkflow), keyEquivalent: "")
        alfredWorkflow.toolTip = String(localized: "integrations.alfred.help", defaultValue: "Send selected files and folders from Alfred to the Plupo shelf.")
        menu.addItem(alfredWorkflow)
        let pdfService = NSMenuItem(title: String(localized: "integrations.pdf.install", defaultValue: "Add Plupo to the PDF Menu…"),
                                    action: #selector(installPDFService), keyEquivalent: "")
        pdfService.toolTip = String(localized: "integrations.pdf.help", defaultValue: "Send documents to the Plupo shelf from the PDF menu in the system Print dialog.")
        menu.addItem(pdfService)
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: String(localized: "updates.check", defaultValue: "Check for Updates…"), action: #selector(checkForUpdates), keyEquivalent: ""))
        addShortcutItem(.preferences)
        menu.addItem(NSMenuItem.separator())
        addShortcutItem(.quit)
        
        for item in menu.items where !item.isSeparatorItem { item.target = self }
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

    @objc func installFinderQuickAction() {
        installQuickAction(named: "Add to Plupo")
    }

    @objc func installMailAttachmentsQuickAction() {
        installQuickAction(named: "Add Mail Attachments to Plupo")
    }

    private func installQuickAction(named name: String) {
        let workspace = NSWorkspace.shared
        // The system installer can be present without a Launch Services registration.
        let systemInstaller = FileManager.default.urls(for: .coreServiceDirectory, in: .systemDomainMask).first?
            .appendingPathComponent("Automator Installer.app", isDirectory: true)
        let installer = workspace.urlForApplication(withBundleIdentifier: "com.apple.AutomatorInstaller")
            ?? systemInstaller.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        guard let workflow = Bundle.main.url(forResource: name, withExtension: "workflow"), let installer else {
            showQuickActionInstallError(details: String(localized: "integrations.quickAction.error", defaultValue: "The installer could not open “\(name)”."))
            return
        }
        workspace.open([workflow], withApplicationAt: installer, configuration: .init()) { _, error in
            guard let error else { return }
            Task { @MainActor in
                self.showQuickActionInstallError(details: error.localizedDescription)
            }
        }
    }

    private func showQuickActionInstallError(details: String) {
        showIntegrationMessage(String(localized: "integrations.quickAction.installError", defaultValue: "Could not open the Quick Action installer"), details: details)
    }

    @objc func installAlfredWorkflow() {
        guard let alfred = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.runningwithcrayons.Alfred") else {
            showIntegrationMessage(
                String(localized: "integrations.alfred.required", defaultValue: "Alfred Is Required"),
                details: String(localized: "integrations.alfred.requirements", defaultValue: "Install Alfred with Powerpack, then choose Install Alfred Workflow again.")
            )
            return
        }
        guard let workflow = Bundle.main.url(forResource: "Add-to-Plupo", withExtension: "alfredworkflow") else {
            showAlfredWorkflowOpenError()
            return
        }
        NSWorkspace.shared.open([workflow], withApplicationAt: alfred, configuration: .init()) { _, error in
            guard error != nil else { return }
            Task { @MainActor in self.showAlfredWorkflowOpenError() }
        }
    }

    private func showAlfredWorkflowOpenError() {
        showIntegrationMessage(
            String(localized: "integrations.alfred.openError", defaultValue: "Could Not Open the Alfred Workflow"),
            details: String(localized: "integrations.alfred.retry", defaultValue: "Open Alfred and try installing the workflow again.")
        )
    }

    @objc func installPDFService() {
        let title = String(localized: "integrations.pdf.setup", defaultValue: "Set Up PDF Import")
        let instructions = String(localized: "integrations.pdf.successHelp", defaultValue: "In the system Print dialog, choose PDF → Add PDF to Plupo to put the document on your shelf.")
        let fallback = String(localized: "integrations.pdf.alternative", defaultValue: "You can also open Print → PDF → Edit Menu…, click +, and select Plupo in Applications.")
        guard let home = FileManager.default.homeDirectory(forUser: NSUserName()) else {
            showIntegrationMessage(title, details: fallback)
            return
        }
        let library = home.appendingPathComponent("Library", isDirectory: true)
        let services = library.appendingPathComponent("PDF Services", isDirectory: true)

        let picker = NSOpenPanel()
        picker.title = title
        picker.message = instructions + "\n\n" + String(localized: "integrations.pdf.folderHelp", defaultValue: "Select the PDF Services folder. If it’s missing, create it inside Library using New Folder.")
        picker.prompt = String(localized: "integrations.pdf.confirm", defaultValue: "Add to PDF Menu")
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.canCreateDirectories = true
        picker.directoryURL = FileManager.default.fileExists(atPath: services.path) ? services : library
        guard picker.runModal() == .OK, let folder = picker.url else { return }
        guard folder.resolvingSymlinksInPath().path == services.resolvingSymlinksInPath().path else {
            showIntegrationMessage(String(localized: "integrations.pdf.chooseFolder", defaultValue: "Select the PDF Services Folder"), details: fallback)
            return
        }

        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let destination = folder.appendingPathComponent("Add PDF to Plupo")
        let app = Bundle.main.bundleURL.resolvingSymlinksInPath()
        let files = FileManager.default
        do {
            if destination.resolvingSymlinksInPath().path != app.path {
                try files.createSymbolicLink(at: destination, withDestinationURL: app)
            }
            showIntegrationMessage(String(localized: "integrations.pdf.success", defaultValue: "Plupo Added to the PDF Menu"), details: instructions)
        } catch {
            showIntegrationMessage(String(localized: "integrations.pdf.installError", defaultValue: "Could Not Add Plupo to the PDF Menu"), details: fallback)
        }
    }

    private func showIntegrationMessage(_ title: String, details: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = details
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
