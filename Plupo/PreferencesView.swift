//
//  PreferencesView.swift
//  Plupo
//
//  Created by Antigravity on 06.06.2026.
//

import SwiftUI
import ServiceManagement
import UniformTypeIdentifiers

struct PreferencesView: View {
    var persistence: ShelfPersistence? = nil
    @EnvironmentObject var prefs: PreferencesStore
    @ObservedObject private var shelfShortcut = ShelfShortcut.shared
    @ObservedObject private var monitoredFolders = FolderMonitors.shared
    @ObservedObject private var legacyFolder = ScreenshotMonitor.downloads
    @ObservedObject private var screenshots = ScreenshotMonitor.shared
    @ObservedObject private var updates = UpdateChecker.shared

    var body: some View {
        VStack(spacing: 0) {
            TabView {
                preferencesPage {
                    GroupBox(label: Text("Side Shelf").font(.system(size: 11, weight: .bold))) {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text("Screen Edge:")
                                    .frame(width: 110, alignment: .leading)
                                Picker("", selection: $prefs.position) {
                                    ForEach(ShelfPosition.allCases, id: \.self) { pos in
                                        Text(pos.rawValue).tag(pos)
                                    }
                                }
                                .pickerStyle(.segmented)
                            }

                            HStack {
                                Text("Show Shelf:")
                                    .frame(width: 110, alignment: .leading)
                                Picker("", selection: $prefs.showBehavior) {
                                    ForEach(ShowBehavior.allCases, id: \.self) { behavior in
                                        Text(behavior.title).tag(behavior)
                                    }
                                }
                                .pickerStyle(.menu)
                            }

                            Toggle("Show when a drag starts", isOn: $prefs.showOnDragStart)
                                .disabled(prefs.showBehavior != .dragStarts)
                            Toggle("Show near screen edge", isOn: $prefs.showNearScreenEdge)
                                .disabled(prefs.showBehavior != .dragStarts)
                            Toggle("Show when shaking while dragging", isOn: $prefs.showOnShake)
                                .disabled(prefs.showBehavior != .dragStarts)
                            Toggle("Show while holding Fn", isOn: $shelfShortcut.showShelfWhileHoldingFn)
                            Picker("Shake sensitivity", selection: $prefs.shakeSensitivity) {
                                ForEach(ShakeSensitivity.allCases, id: \.self) { level in
                                    Text(level.rawValue).tag(level)
                                }
                            }
                            .disabled(prefs.showBehavior != .dragStarts || !prefs.anyShelfShowsOnShake)
                            Toggle("Drop files near the camera notch", isOn: $prefs.dropToNotch)
                            Text("On MacBooks with a notch, drag files to the strip just below the camera.")
                                .font(.caption).foregroundStyle(.secondary)

                        }
                        .padding(.vertical, 8)
                        .padding(.horizontal, 4)
                    }
                    pointerPlacementSettings
                    GroupBox("Excluded Apps") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Skip automatic shelf activation when a drag starts in these apps.")
                                .font(.caption).foregroundStyle(.secondary)
                            ForEach(prefs.excludedDragApps.keys.sorted(), id: \.self) { id in
                                HStack {
                                    Text(prefs.excludedDragApps[id] ?? id)
                                    Spacer()
                                    Button {
                                        prefs.excludedDragApps.removeValue(forKey: id)
                                    } label: {
                                        Image(systemName: "minus.circle")
                                    }
                                    .accessibilityLabel("Remove \(prefs.excludedDragApps[id] ?? id)")
                                }
                            }
                            Button("Add App…", action: addExcludedDragApp)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                    }
                    GroupBox(label: Text("Items & Dragging").font(.system(size: 11, weight: .bold))) {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text("Card Size:")
                                    .frame(width: 110, alignment: .leading)
                                Picker("", selection: $prefs.iconSize) {
                                    ForEach(IconSize.allCases, id: \.self) { size in
                                        Text(size.rawValue).tag(size)
                                    }
                                }
                                .pickerStyle(.segmented)
                            }

                            Toggle("Keep items on shelf after dragging them out", isOn: $prefs.keepItemsAfterDrag)
                                .font(.system(size: 11))

                            Text("By default, items are automatically removed from Plupo when you drag them into another application.")
                                .font(.system(size: 10))
                                .foregroundColor(.secondary)
                                .padding(.leading, 18)
                        }
                        .padding(.vertical, 8)
                        .padding(.horizontal, 4)
                    }
                }
                .tabItem { Label("Shelf", systemImage: "rectangle.righthalf.inset.filled") }

                preferencesPage {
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
                                Button(screenshots.folder == nil ? "Choose Folder…" : "Change Folder…") {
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
                                     ? "Screenshot added to the shelf."
                                     : "Take a screenshot with Shift-Command-4 to test this folder.")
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
                .tabItem { Label("Monitoring", systemImage: "folder") }

                preferencesPage {
                    shortcutSettings
                }
                .tabItem { Label("Shortcuts", systemImage: "keyboard") }

                preferencesPage {
                    if let persistence { ShelfPrivacySettings(persistence: persistence) }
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
                }
                .tabItem { Label("General", systemImage: "gearshape") }
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)

            Divider()

            HStack {
                Spacer()
                Button("Done") { NSApp.keyWindow?.close() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 500, height: 420)
        .onAppear { prefs.refreshLoginStatus() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            prefs.refreshLoginStatus()
        }
    }

    private func preferencesPage<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16, content: content)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
        }
    }

    private var pointerPlacementSettings: some View {
        let distance = PreferencesStore.pointerShelfPresetDistance
        return GroupBox("Shelf Near Pointer") {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Show when a drag starts", isOn: $prefs.showPointerOnDragStart)
                    .disabled(prefs.showBehavior != .dragStarts)
                Toggle("Show when shaking while dragging", isOn: $prefs.showNearPointerOnShake)
                    .disabled(prefs.showBehavior != .dragStarts)
                Toggle("Show while holding Fn", isOn: $shelfShortcut.showPointerShelfWhileHoldingFn)
                if (prefs.showOnDragStart && prefs.showPointerOnDragStart)
                    || (prefs.showOnShake && prefs.showNearPointerOnShake)
                    || (shelfShortcut.showShelfWhileHoldingFn && shelfShortcut.showPointerShelfWhileHoldingFn) {
                    Text("When both shelves use the same trigger, the shelf near the pointer takes priority.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    pointerPlacementPreset("Above", x: 0, y: -distance)
                    pointerPlacementPreset("Below", x: 0, y: distance)
                    pointerPlacementPreset("Left", x: -distance, y: 0)
                    pointerPlacementPreset("Right", x: distance, y: 0)
                }
                HStack(spacing: 16) {
                    LabeledContent("X") {
                        TextField("X", value: $prefs.pointerShelfOffsetX, format: .number.grouping(.never))
                            .labelsHidden()
                            .frame(width: 68)
                    }
                    .fixedSize()
                    LabeledContent("Y") {
                        TextField("Y", value: $prefs.pointerShelfOffsetY, format: .number.grouping(.never))
                            .labelsHidden()
                            .frame(width: 68)
                    }
                    .fixedSize()
                    Text("pt")
                        .foregroundStyle(.secondary)
                }
                Text("Offsets from the pointer to the shelf center. Positive X moves right, positive Y moves down.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
        }
    }

    private func pointerPlacementPreset(_ title: String, x: Int, y: Int) -> some View {
        Button(title) {
            prefs.pointerShelfOffsetX = x
            prefs.pointerShelfOffsetY = y
        }
    }

    private var shortcutSettings: some View {
        VStack(alignment: .leading, spacing: 12) {
            GroupBox("Global") {
                VStack(spacing: 6) {
                    bindingRow("Toggle Shelf", primary: shelfShortcut.choice == .custom
                               ? shelfShortcut.customShelf?.title ?? "Off" : shelfShortcut.choice.rawValue,
                               id: 4, record: { shelfShortcut.recordCustom(clipboard: false) },
                               clear: { shelfShortcut.apply(.disabled) })
                    bindingRow("Add from Clipboard", primary: shelfShortcut.clipboardChoice == .custom
                               ? shelfShortcut.customClipboard?.title ?? "Off" : shelfShortcut.clipboardChoice.title,
                               id: 5, record: { shelfShortcut.recordCustom(clipboard: true) },
                               clear: { shelfShortcut.applyClipboard(.disabled) })
                    bindingRow("Show near pointer during drag", primary: shelfShortcut.pointerShortcutTitle,
                               id: 6, record: { shelfShortcut.recordPointerShortcut() },
                               clear: { shelfShortcut.clearPointerShortcut() })
                    ForEach([shelfShortcut.errorMessage, shelfShortcut.clipboardError,
                             shelfShortcut.pointerShortcutError, shelfShortcut.alternateShortcutError]
                        .compactMap { $0 }, id: \.self) { error in
                        Text(error).font(.caption).foregroundStyle(.red)
                    }
                    HStack {
                        Button("Restore Global Defaults") {
                            shelfShortcut.clearPointerShortcut()
                            for id in UInt32(4)...UInt32(6) { shelfShortcut.clearAlternate(id) }
                            shelfShortcut.applyClipboard(.disabled)
                            shelfShortcut.apply(.yoink)
                            shelfShortcut.applyClipboard(.doubleF5)
                        }
                        .buttonStyle(.link)
                        Spacer()
                    }
                }
                .padding(8)
            }

            GroupBox("Menu and Preferences") {
                VStack(spacing: 6) {
                    ForEach(MenuShortcutAction.allCases) { action in
                        let disabled = shelfShortcut.disabledMenuShortcuts.contains(action.rawValue)
                        HStack(spacing: 8) {
                            Text(action.rawValue).frame(maxWidth: .infinity, alignment: .leading)
                            keyButton(disabled ? "Off" : (shelfShortcut.menuShortcuts[action.rawValue]?.title
                                      ?? "⌘" + action.defaultKey.uppercased()),
                                      record: { shelfShortcut.recordMenuShortcut(action) },
                                      clear: { shelfShortcut.disabledMenuShortcuts.insert(action.rawValue) })
                            keyButton(shelfShortcut.menuShortcuts[action.alternateKey]?.title ?? "Not set",
                                      record: {
                                          if let shortcut = RecordedShortcut.record() {
                                              shelfShortcut.menuShortcuts[action.alternateKey] = shortcut
                                          }
                                      },
                                      clear: { shelfShortcut.menuShortcuts.removeValue(forKey: action.alternateKey) })
                        }
                    }
                    HStack {
                        Button("Restore Menu Defaults") {
                            shelfShortcut.menuShortcuts.removeAll()
                            shelfShortcut.disabledMenuShortcuts.removeAll()
                        }
                        .buttonStyle(.link)
                        Spacer()
                    }
                }
                .padding(8)
            }

            GroupBox("Shelf gestures") {
                VStack(spacing: 6) {
                    fixedBindingRow("Select multiple cards", "⌘-click")
                    fixedBindingRow("Move original files", "⌘ during drag")
                    fixedBindingRow("Copy files", "⌥ during drag")
                    fixedBindingRow("Keep items on shelf", "⇧ at drop")
                }
                .padding(8)
            }
        }
    }

    private func bindingRow(_ action: String, primary: String, id: UInt32,
                            record: @escaping () -> Void, clear: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Text(action).frame(maxWidth: .infinity, alignment: .leading)
            keyButton(primary, record: record, clear: clear)
            keyButton(shelfShortcut.alternateShortcuts[id]?.title ?? "Not set",
                      record: { shelfShortcut.recordAlternate(id) },
                      clear: { shelfShortcut.clearAlternate(id) })
        }
    }

    private func keyButton(_ title: String, record: @escaping () -> Void,
                           clear: @escaping () -> Void) -> some View {
        HStack(spacing: 3) {
            Button(action: record) {
                Text(title).lineLimit(1).frame(maxWidth: .infinity)
            }
            Button(action: clear) { Image(systemName: "xmark.circle") }
                .buttonStyle(.borderless)
                .disabled(title == "Off" || title == "Not set")
                .accessibilityLabel("Clear shortcut")
        }
        .frame(width: 108)
    }

    private func fixedBindingRow(_ action: String, _ keys: String) -> some View {
        HStack(spacing: 8) {
            Text(action).frame(maxWidth: .infinity, alignment: .leading)
            Text(keys).foregroundStyle(.secondary).frame(width: 224)
        }
    }

    private func addExcludedDragApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        guard panel.runModal() == .OK, let url = panel.url,
              let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return }
        prefs.excludedDragApps[id] = url.deletingPathExtension().lastPathComponent
    }


}

#Preview {
    PreferencesView()
        .environmentObject(PreferencesStore.shared)
}

private struct MonitoredFolderSettings: View {
    @ObservedObject var monitor: ScreenshotMonitor
    let folders: FolderMonitors

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Toggle(monitor.folder?.lastPathComponent ?? "Unavailable Folder", isOn: Binding(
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
            Toggle("Keep all arrivals in one stack", isOn: $monitor.useSingleStack)
            if let error = monitor.errorMessage {
                Text(error).font(.caption).foregroundStyle(.red)
            }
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
                        Text("Exports and created ZIP files can exist temporarily on disk. Plupo removes them at normal exit or the next launch.")
                        Text("Recent Copy To and Move To folders are saved locally as separate bookmarks.")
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
