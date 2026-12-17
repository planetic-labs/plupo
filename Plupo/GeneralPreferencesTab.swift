import SwiftUI
import ServiceManagement

struct GeneralPreferencesTab: View {
    @ObservedObject var prefs: PreferencesStore
    @ObservedObject var updates: UpdateChecker
    // Share the native update dialog's preference so users can revoke it here.
    @AppStorage("SUAutomaticallyUpdate") private var automaticInstall = false
    let persistence: ShelfPersistence?

    var body: some View {
        if let persistence { ShelfPrivacySettings(persistence: persistence) }
        ClipboardHistorySettings()
        GroupBox(label: Text("settings.system").font(.system(size: 11, weight: .bold))) {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("settings.login.enabled", isOn: Binding(get: { prefs.launchAtLogin }, set: { prefs.setLaunchAtLogin($0) }))
                    .font(.system(size: 11))

                if prefs.loginRequiresApproval {
                    Button("settings.login.allow") {
                        SMAppService.openSystemSettingsLoginItems()
                    }
                }
                if let error = prefs.loginError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }

                Text("settings.login.help")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .padding(.leading, 18)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 4)
        }
        GroupBox("operations.performance") {
            Stepper(value: $prefs.concurrentActions, in: 1...8) {
                HStack {
                    Text("operations.limit")
                    Spacer()
                    Text(verbatim: String(prefs.concurrentActions)).monospacedDigit()
                }
            }.padding(6)
        }
        IntegrationSettings()
        GroupBox(label: Text("settings.updates.title").font(.system(size: 11, weight: .bold))) {
            VStack(alignment: .leading, spacing: 10) {
                Picker("settings.updates.frequency", selection: $updates.schedule) {
                    Text("settings.updates.daily").tag(UpdateChecker.Schedule.daily)
                    Text("settings.updates.weekly").tag(UpdateChecker.Schedule.weekly)
                    Text("settings.updates.launch").tag(UpdateChecker.Schedule.launch)
                    Text("settings.updates.manual").tag(UpdateChecker.Schedule.manual)
                }
                if updates.schedule.interval != nil {
                    Text("settings.updates.help")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if automaticInstall {
                    Toggle("settings.updates.install", isOn: $automaticInstall)
                }
                Toggle("settings.updates.preview", isOn: $updates.previewEnabled)
                Text("settings.updates.previewHelp")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("updates.check") { updates.check() }
                    Spacer()
                    if let version = updates.installedVersion {
                        Text(String(localized: "settings.updates.installedVersion", defaultValue: "Installed version: \(version)"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(8)
        }
    }
}

private struct ShelfPrivacySettings: View {
    @ObservedObject var persistence: ShelfPersistence
    @State private var confirmRemoval = false
    @State private var error: String?

    var body: some View {
        GroupBox("privacy.title") {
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

    private func changeShelfSaving(_ enabled: Bool) {
        do {
            try persistence.setEnabled(enabled)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct IntegrationSettings: View {
    var body: some View {
        GroupBox(label: Text("settings.integrations.title").font(.system(size: 11, weight: .bold))) {
            VStack(alignment: .leading, spacing: 10) {
                Button("integrations.finder.install") { installQuickAction(named: "Add to Plupo") }
                    .help("integrations.finder.help")
                Button("integrations.mail.install") { installQuickAction(named: "Add Mail Attachments to Plupo") }
                    .help("integrations.mail.help")
                Button("integrations.alfred.install", action: installAlfredWorkflow)
                    .help("integrations.alfred.help")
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

    private func installAlfredWorkflow() {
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
