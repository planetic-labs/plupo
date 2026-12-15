import SwiftUI

struct MonitoringPreferencesTab: View {
    @ObservedObject var prefs: PreferencesStore
    @ObservedObject var monitoredFolders: FolderMonitors
    @ObservedObject var legacyFolder: ScreenshotMonitor
    @ObservedObject var screenshots: ScreenshotMonitor

    var body: some View {
        GroupBox(label: Text("Screenshots").font(.system(size: 11, weight: .bold))) {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Add new screenshots to the shelf", isOn: Binding(
                    get: { screenshots.isMonitoring },
                    set: { screenshots.setEnabled($0) }
                ))
                .disabled(screenshots.folder == nil)
                Toggle("Copy new screenshots to the clipboard", isOn: $prefs.copyNewScreenshots)
                    .disabled(!screenshots.isMonitoring)

                HStack {
                    Button(screenshots.folder == nil ? String(localized: "Choose Folder…") : String(localized: "Change Folder…")) {
                        screenshots.chooseFolder()
                    }
                    if let folder = screenshots.folder {
                        Text(folder.lastPathComponent)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(folder.path)
                    }
                }

                if let error = screenshots.errorMessage {
                    Text(error).font(.caption).foregroundStyle(.red)
                } else if screenshots.isMonitoring {
                    Text(screenshots.detectedScreenshot
                         ? String(localized: "Screenshot added to the shelf.")
                         : String(localized: "Take a screenshot with Shift-Command-4 to test this folder."))
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Choose the folder where macOS saves screenshots.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(8)
        }
        GroupBox(label: Text("Folder Monitoring").font(.system(size: 11, weight: .bold))) {
            VStack(alignment: .leading, spacing: 10) {
                if legacyFolder.folder != nil || legacyFolder.errorMessage != nil {
                    MonitoredFolderSettings(monitor: legacyFolder, folders: monitoredFolders)
                }
                ForEach(monitoredFolders.entries) { entry in
                    MonitoredFolderSettings(monitor: entry.monitor, folders: monitoredFolders)
                }
                Button("Add Folder…") { monitoredFolders.add() }
                if let error = monitoredFolders.errorMessage {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }
            .padding(8)
        }
    }
}

private struct MonitoredFolderSettings: View {
    @ObservedObject var monitor: ScreenshotMonitor
    let folders: FolderMonitors

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Toggle(monitor.folder?.lastPathComponent ?? String(localized: "Unavailable Folder"), isOn: Binding(
                    get: { monitor.isMonitoring },
                    set: { monitor.setEnabled($0) }
                ))
                .disabled(monitor.folder == nil)
                .help(monitor.folder?.path ?? "")
                Spacer()
                Button("Change…") { monitor.chooseFolder(excluding: folders.otherFolders(than: monitor)) }
                Button {
                    folders.remove(monitor)
                } label: {
                    Image(systemName: "minus.circle")
                }
                .accessibilityLabel("Remove monitored folder")
            }
            TextField("File Extensions", text: $monitor.extensions, prompt: Text("All files"))
            Text("Separate extensions with commas, for example pdf, png.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Stepper("Import delay: \(Duration.seconds(monitor.processingDelay), format: .units(allowed: [.seconds], fractionalPart: .show(length: 1)))",
                    value: $monitor.processingDelay, in: 0...10, step: 0.2)
                .help("Wait before adding a batch of new files to the shelf.")
            Toggle("Keep all arrivals in one stack", isOn: $monitor.useSingleStack)
            if let error = monitor.errorMessage {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
    }
}
