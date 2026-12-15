import SwiftUI

struct MonitoringPreferencesTab: View {
    @ObservedObject var prefs: PreferencesStore
    @ObservedObject var monitoredFolders: FolderMonitors
    @ObservedObject var legacyFolder: ScreenshotMonitor
    @ObservedObject var screenshots: ScreenshotMonitor

    var body: some View {
        GroupBox(label: Text("monitoring.screenshots.title").font(.system(size: 11, weight: .bold))) {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("monitoring.screenshots.enabled", isOn: Binding(
                    get: { screenshots.isMonitoring },
                    set: { screenshots.setEnabled($0) }
                ))
                .disabled(screenshots.folder == nil)
                Toggle("monitoring.screenshots.copy", isOn: $prefs.copyNewScreenshots)
                    .disabled(!screenshots.isMonitoring)

                HStack {
                    Button(screenshots.folder == nil ? String(localized: "monitoring.chooseFolder", defaultValue: "Choose Folder…") : String(localized: "monitoring.folder.change", defaultValue: "Change Folder…")) {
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
                         ? String(localized: "monitoring.screenshots.detected", defaultValue: "Screenshot added to the shelf.")
                         : String(localized: "monitoring.screenshots.test", defaultValue: "Take a screenshot with Shift-Command-4 to test this folder."))
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("monitoring.screenshots.help")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(8)
        }
        GroupBox(label: Text("monitoring.folder.title").font(.system(size: 11, weight: .bold))) {
            VStack(alignment: .leading, spacing: 10) {
                if legacyFolder.folder != nil || legacyFolder.errorMessage != nil {
                    MonitoredFolderSettings(monitor: legacyFolder, folders: monitoredFolders)
                }
                ForEach(monitoredFolders.entries) { entry in
                    MonitoredFolderSettings(monitor: entry.monitor, folders: monitoredFolders)
                }
                Button("monitoring.folder.add") { monitoredFolders.add() }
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
                Toggle(monitor.folder?.lastPathComponent ?? String(localized: "monitoring.folder.unavailable", defaultValue: "Unavailable Folder"), isOn: Binding(
                    get: { monitor.isMonitoring },
                    set: { monitor.setEnabled($0) }
                ))
                .disabled(monitor.folder == nil)
                .help(monitor.folder?.path ?? "")
                Spacer()
                Button("monitoring.change") { monitor.chooseFolder(excluding: folders.otherFolders(than: monitor)) }
                Button {
                    folders.remove(monitor)
                } label: {
                    Image(systemName: "minus.circle")
                }
                .accessibilityLabel("monitoring.folder.remove")
            }
            TextField("monitoring.extensions.title", text: $monitor.extensions, prompt: Text("monitoring.extensions.all"))
            Text("monitoring.extensions.help")
                .font(.caption)
                .foregroundStyle(.secondary)
            Stepper(String(localized: "monitoring.delay", defaultValue: "Import delay: \(Duration.seconds(monitor.processingDelay), format: .units(allowed: [.seconds], fractionalPart: .show(length: 1)))"),
                    value: $monitor.processingDelay, in: 0...10, step: 0.2)
                .help("monitoring.delay.help")
            Toggle("monitoring.stack.enabled", isOn: $monitor.useSingleStack)
            if let error = monitor.errorMessage {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
    }
}
