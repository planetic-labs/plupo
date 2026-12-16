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
