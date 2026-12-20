import SwiftUI
import ServiceManagement

struct GeneralPreferencesTab: View {
    @ObservedObject var prefs: PreferencesStore
    @ObservedObject var updates: UpdateChecker
    var body: some View {
        PreferencesCard {
            toggleRow("settings.menuBar.visible", symbol: "menubar.rectangle",
                      isOn: Binding(get: { prefs.showMenuBarIcon }, set: prefs.setMenuBarIconVisible))
            Divider()
            HStack {
                Label("settings.menuBar.icon", systemImage: "square.and.arrow.down")
                Spacer()
                Picker("settings.menuBar.icon", selection: .constant(0)) {
                    Text("settings.menuBar.icon.pending").tag(0)
                }
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
                .disabled(true)
            }
        }
        PreferencesCard {
            VStack(alignment: .leading, spacing: 10) {
                toggleRow("settings.login.enabled", symbol: "person.crop.circle",
                          isOn: Binding(get: { prefs.launchAtLogin }, set: prefs.setLaunchAtLogin))

                if prefs.loginRequiresApproval {
                    Button("settings.login.allow") {
                        SMAppService.openSystemSettingsLoginItems()
                    }
                }
                if let error = prefs.loginError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }

                Divider()
                toggleRow("settings.dock.visible", symbol: "dock.rectangle",
                          isOn: Binding(get: { prefs.showDockIcon }, set: prefs.setDockIconVisible))
            }
        }
        PreferencesCard {
            HStack {
                Label("settings.data.title", systemImage: "externaldrive")
                Spacer()
                Button("temporary.manage") {
                    prefs.showTemporaryDataFirst = false
                    prefs.showingApplicationData = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        PreferencesCard {
            Stepper(value: $prefs.concurrentActions, in: 1...8) {
                HStack {
                    Label("operations.limit", systemImage: "gauge")
                    Spacer()
                    Text(verbatim: String(prefs.concurrentActions)).monospacedDigit()
                }
            }
            .controlSize(.small)
        }
        PreferencesCard {
            HStack {
                Label("settings.updates.frequency", systemImage: "arrow.down.circle")
                Spacer()
                Picker("settings.updates.frequency", selection: $updates.schedule) {
                    Text("settings.updates.daily").tag(UpdateChecker.Schedule.daily)
                    Text("settings.updates.weekly").tag(UpdateChecker.Schedule.weekly)
                    Text("settings.updates.launch").tag(UpdateChecker.Schedule.launch)
                    Text("settings.updates.manual").tag(UpdateChecker.Schedule.manual)
                }
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
            }
            Divider()
            toggleRow("settings.updates.preview", symbol: "testtube.2", isOn: $updates.previewEnabled)
        }
    }

    private func toggleRow(_ title: LocalizedStringKey, symbol: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Label(title, systemImage: symbol)
            Spacer()
            Toggle(title, isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .fixedSize()
        }
    }

}

private struct ShelfPrivacySettings: View {
    @ObservedObject var persistence: ShelfPersistence
    @State private var confirmRemoval = false
    @State private var error: String?

    var body: some View {
        PreferencesCard("privacy.title", symbol: "lock.shield") {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("privacy.files.enabled", isOn: Binding(
                    get: { persistence.isEnabled },
                    set: { enabled in
                        if enabled { changeShelfSaving(true) } else { confirmRemoval = true }
                    }
                ))
                Text("privacy.files.help")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("privacy.inline.enabled", isOn: Binding(
                    get: { persistence.saveInlineContent == true },
                    set: { persistence.setSaveInlineContent($0) }
                ))
                .disabled(!persistence.isEnabled || persistence.loadResult == .failed)
                Text("privacy.inline.help")
                    .font(.caption).foregroundStyle(.secondary)
                if persistence.hasLegacyContent {
                    Text("privacy.migration.pending")
                        .font(.caption)
                    HStack {
                        Button("privacy.migration.remove") { persistence.setSaveInlineContent(false) }
                        Button("privacy.migration.keep") { persistence.setSaveInlineContent(true) }
                    }
                }
                Button("privacy.delete.action") { confirmRemoval = true }
                    .disabled(!persistence.isEnabled)
                Button("persistence.recovery.action") { showSavedShelfRecovery() }
                DisclosureGroup("privacy.other") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("privacy.clipboard.help")
                        Text("privacy.undo.help")
                        Text("privacy.temporary.help")
                        Text("privacy.destinations.help")
                        Button("privacy.destinations.forget") { RecentFileDestinations.forget() }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.top, 4)
                }
                if let message = error ?? persistence.message {
                    Text(message).font(.caption).foregroundStyle(.red)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
        }
        .confirmationDialog("privacy.delete.title", isPresented: $confirmRemoval) {
            Button("privacy.delete.confirm", role: .destructive) { changeShelfSaving(false) }
        } message: {
            Text("privacy.delete.help")
        }
    }

    private func showSavedShelfRecovery() {
        let alert = NSAlert()
        alert.messageText = String(localized: "persistence.recovery.title", defaultValue: "Saved Shelf Recovery")
        if persistence.loadResult == .failed {
            alert.informativeText = String(localized: "persistence.recovery.instructions", defaultValue: "The original snapshot is still in place. If you have a compatible copy, locate the snapshot in Finder, replace it, then choose Retry.")
        } else {
            alert.informativeText = persistence.message ?? String(localized: "persistence.recovery.help", defaultValue: "You can locate the saved shelf or retry saving.")
        }
        alert.addButton(withTitle: String(localized: "common.retry", defaultValue: "Retry"))
        alert.addButton(withTitle: String(localized: "files.reveal", defaultValue: "Show in Finder"))
        alert.addButton(withTitle: String(localized: "common.close", defaultValue: "Close"))
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            persistence.retry()
            if let message = persistence.message {
                let failure = NSAlert()
                failure.messageText = String(localized: "persistence.recovery.error", defaultValue: "Shelf recovery needs attention")
                failure.informativeText = message
                failure.runModal()
            }
        case .alertSecondButtonReturn:
            NSWorkspace.shared.activateFileViewerSelecting([persistence.location])
        default:
            break
        }
    }

    private func changeShelfSaving(_ enabled: Bool) {
        do {
            try persistence.setEnabled(enabled)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct IntegrationSettings: View {
    var body: some View {
        PreferencesCard("settings.integrations.title", symbol: "link") {
            VStack(alignment: .leading, spacing: 10) {
                Button("integrations.finder.install") { installQuickAction(named: "Add to Plupo") }
                    .help("integrations.finder.help")
                Button("integrations.mail.install") { installQuickAction(named: "Add Mail Attachments to Plupo") }
                    .help("integrations.mail.help")
                Button("integrations.pdf.install", action: installPDFService)
                    .help("integrations.pdf.help")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
        }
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

    private func installPDFService() {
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
}

struct ApplicationDataView: View {
    private enum Page: Hashable { case application, temporary, extensions }
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: ShelfViewModel
    let persistence: ShelfPersistence?
    @State private var page: Page

    init(model: ShelfViewModel, persistence: ShelfPersistence?, showTemporaryFirst: Bool) {
        self.model = model
        self.persistence = persistence
        _page = State(initialValue: showTemporaryFirst ? .temporary : .application)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("settings.data.title").font(.title2.weight(.semibold))
            Picker("settings.data.title", selection: $page) {
                Text("settings.data.application").tag(Page.application)
                Text("temporary.title").tag(Page.temporary)
                Text("settings.tab.extensions").tag(Page.extensions)
            }.pickerStyle(.segmented).labelsHidden()

            switch page {
            case .temporary:
                TemporaryFileList(model: model)
            case .application:
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let persistence { ShelfPrivacySettings(persistence: persistence) }
                        ClipboardHistorySettings()
                        PreferencesCard("settings.data.managed", symbol: "folder") {
                            Text("settings.data.managed.help").font(.caption).foregroundStyle(.secondary)
                            revealButton(PlupoTemporaryFiles.managed)
                        }
                    }
                }
            case .extensions:
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        PreferencesCard("settings.data.extensions", symbol: "puzzlepiece.extension") {
                            Text("settings.data.extensions.help").font(.caption).foregroundStyle(.secondary)
                            revealButton(ExtensionAPI.defaultDataRoot)
                        }
                        ForEach(ShelfExtension.catalog()) { extensionProfile in
                            let folder = ExtensionAPI.dataURL(for: extensionProfile.storageID, in: ExtensionAPI.defaultDataRoot)
                            if FileManager.default.fileExists(atPath: folder.path) {
                                HStack {
                                    Label { Text(verbatim: extensionProfile.name) } icon: { Image(systemName: "folder") }
                                    Spacer()
                                    revealButton(folder)
                                }.padding(10)
                            }
                        }
                    }
                }
            }
            Divider()
            HStack {
                Spacer()
                Button("common.done") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 600, height: 465)
    }

    private func revealButton(_ folder: URL) -> some View {
        Button("files.reveal") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
            .disabled(!FileManager.default.fileExists(atPath: folder.path))
    }
}

struct TemporaryFileList: View {
    typealias File = PlupoTemporaryFiles.TemporaryFile
    @ObservedObject var model: ShelfViewModel
    @State private var files: [File] = []
    @State private var selected: File?
    @State private var issue: String?
    @State private var loading = true
    @State private var refresh = UUID()

    private func status(_ use: ShelfViewModel.FileUse) -> LocalizedStringKey {
        switch use {
        case .busy: "temporary.busy"
        case .shelf: "temporary.shelf"
        case .undo: "temporary.undo"
        case .history: "temporary.history"
        case .waiting: "temporary.waiting"
        case .inactive: "temporary.inactive"
        case .unused: "temporary.unused"
        }
    }

    private func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func row(_ file: File) -> some View {
        let use = model.fileUse(file)
        return HStack(spacing: 10) {
            Image(systemName: file.kind == .archive ? "doc.zipper" : "doc")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: file.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                HStack {
                    Text(status(use))
                    Text(file.date.formatted(date: .abbreviated, time: .standard))
                }.font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(verbatim: size(file.size)).monospacedDigit()
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([file.url])
            } label: { Label("temporary.reveal", systemImage: "magnifyingglass") }
            .help("temporary.reveal")
            Button(role: .destructive) { selected = file } label: {
                Label("temporary.delete", systemImage: "trash")
            }.disabled(use == .busy).help("temporary.delete")
        }.labelStyle(.iconOnly).buttonStyle(.borderless).padding(.vertical, 4)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("temporary.title").font(.headline)
                Spacer()
                Text(verbatim: size(files.reduce(0) { $0 + $1.size })).monospacedDigit()
                Button { refresh = UUID() } label: {
                    Label("temporary.refresh", systemImage: "arrow.clockwise")
                }.labelStyle(.iconOnly).help("temporary.refresh")
            }
            List(files) { file in row(file) }
                .overlay {
                    if loading { ProgressView() }
                    else if files.isEmpty { Text("temporary.empty").foregroundStyle(.secondary) }
                }
            if let issue { Text(verbatim: issue).foregroundStyle(.red) }
            Text("temporary.scope").font(.caption).foregroundStyle(.secondary)
        }
        .task(id: refresh) {
            repeat {
                let snapshot = await Task.detached(priority: .utility) {
                    PlupoTemporaryFiles.inventory(includeInactive: true)
                }.value
                guard !Task.isCancelled else { return }
                files = snapshot
                loading = false
                try? await Task.sleep(for: .seconds(5))
            } while !Task.isCancelled
        }
        .alert("temporary.confirm", isPresented: Binding(get: { selected != nil }, set: {
            if !$0 { selected = nil }
        }), presenting: selected) { file in
            Button("temporary.delete", role: .destructive) {
                do {
                    try model.deleteTemporaryFile(file)
                    files.removeAll { $0.id == file.id }
                    issue = nil
                } catch { issue = error.localizedDescription }
                refresh = UUID()
            }
            Button("common.cancel", role: .cancel) {}
        } message: { file in
            Text(verbatim: file.url.lastPathComponent + " (" + size(file.size) + ")\n\n" + String(localized: "temporary.warning"))
        }
    }
}
