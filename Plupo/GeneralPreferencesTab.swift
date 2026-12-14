import SwiftUI
import ServiceManagement

struct GeneralPreferencesTab: View {
    @ObservedObject var prefs: PreferencesStore
    @ObservedObject var updates: UpdateChecker
    let persistence: ShelfPersistence?

    var body: some View {
        if let persistence { ShelfPrivacySettings(persistence: persistence) }
        ClipboardHistorySettings()
        GroupBox(label: Text("System").font(.system(size: 11, weight: .bold))) {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Launch Plupo at login", isOn: Binding(get: { prefs.launchAtLogin }, set: { prefs.setLaunchAtLogin($0) }))
                    .font(.system(size: 11))

                if prefs.loginRequiresApproval {
                    Button("Allow in System Settings…") {
                        SMAppService.openSystemSettingsLoginItems()
                    }
                }
                if let error = prefs.loginError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }

                Text("Starts the app automatically when you log into your Mac so it's always ready.")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .padding(.leading, 18)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 4)
        }
        GroupBox(label: Text("Updates").font(.system(size: 11, weight: .bold))) {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Check for updates on launch", isOn: $updates.automaticallyChecks)
                Text("Checks GitHub when Plupo starts. Updates are downloaded and installed manually.")
                    .font(.caption).foregroundStyle(.secondary)
                Button(updates.isChecking ? "Checking…" : "Check for Updates…") {
                    updates.check()
                }
                .disabled(updates.isChecking)
            }
            .padding(8)
        }
        ExperimentalFeaturesSettings()
    }
}

private struct ExperimentalFeaturesSettings: View {
    @AppStorage(ExperimentalUpdateInstaller.enabledKey) private var enabled = false
    @State private var showsConfigurationNotice = false

    var body: some View {
        GroupBox("Experimental Features") {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Enable experimental features", isOn: $enabled)
                Text("Try features that are still being tested.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if enabled {
                    Button("Check for One-Click Updates…") {
                        let installer = ExperimentalUpdateInstaller.shared
                        if installer.isConfigured {
                            installer.check()
                        } else {
                            showsConfigurationNotice = true
                        }
                    }
                    Text("Downloads and installs a signed update after you confirm. The regular update check is still available.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
        }
        .alert("Update Feed Not Configured", isPresented: $showsConfigurationNotice) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("This build includes Sparkle. To install an update, configure a feed URL and public signing key when building Plupo.")
        }
    }
}

private struct ShelfPrivacySettings: View {
    @ObservedObject var persistence: ShelfPersistence
    @State private var confirmRemoval = false
    @State private var error: String?

    var body: some View {
        GroupBox("Shelf Privacy") {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Remember file cards between launches", isOn: Binding(
                    get: { persistence.isEnabled },
                    set: { enabled in
                        if enabled { changeShelfSaving(true) } else { confirmRemoval = true }
                    }
                ))
                Text("Saves names, file bookmarks, and stack membership. File contents stay at their original locations.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Also save text, web links, and images", isOn: Binding(
                    get: { persistence.saveInlineContent == true },
                    set: { persistence.setSaveInlineContent($0) }
                ))
                .disabled(!persistence.isEnabled || persistence.loadResult == .failed)
                Text("Includes pasted passwords, if present, and imported screenshots. With this off, these cards stay in the current session. A saved screenshot copy can outlive its original file.")
                    .font(.caption).foregroundStyle(.secondary)
                if persistence.hasLegacyContent {
                    Text("Earlier saved copies are still on disk. Choose whether to remove them or keep saving this content.")
                        .font(.caption)
                    HStack {
                        Button("Remove Saved Copies") { persistence.setSaveInlineContent(false) }
                        Button("Keep Saving Content") { persistence.setSaveInlineContent(true) }
                    }
                }
                Button("Delete Saved Shelf…") { confirmRemoval = true }
                    .disabled(!persistence.isEnabled)
                DisclosureGroup("Other local data") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Copying and automatic screenshot copying write to the system clipboard. Clearing saved data leaves the clipboard intact.")
                        Text("Restore Last Removed keeps the last removed batch in memory until another removal or quit.")
                        Text("Temporary imports, ZIPs, and transfer copies can stay on disk for at least 24 hours after the last use. Files you explicitly keep in Plupo are stored separately and stay on disk until you delete them.")
                        Text("Recent Copy To and Move To folders are saved locally as separate bookmarks.")
                        Button("Forget Recent Destination Folders") { RecentFileDestinations.forget() }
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
        .confirmationDialog("Delete the saved shelf and turn off restoration?", isPresented: $confirmRemoval) {
            Button("Delete Saved Shelf", role: .destructive) { changeShelfSaving(false) }
        } message: {
            Text("Current cards stay available until you quit. This deletes the saved snapshot from Plupo’s storage.")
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
