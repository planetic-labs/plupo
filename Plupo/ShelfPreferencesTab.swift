import SwiftUI
import UniformTypeIdentifiers

struct ShelfPreferencesTab: View {
    @ObservedObject var prefs: PreferencesStore
    @ObservedObject var shelfShortcut: ShelfShortcut

    var body: some View {
        PreferencesCard("settings.side.title", symbol: "sidebar.right") {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("settings.shelf.edge")
                        .frame(width: 110, alignment: .leading)
                    Picker(String(), selection: $prefs.position) {
                        ForEach(ShelfPosition.allCases, id: \.self) { pos in
                            Text(pos.localizedTitle).tag(pos)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                HStack {
                    Text("settings.shelf.visibility")
                        .frame(width: 110, alignment: .leading)
                    Picker(String(), selection: $prefs.showBehavior) {
                        ForEach(ShowBehavior.allCases, id: \.self) { behavior in
                            Text(behavior.title).tag(behavior)
                        }
                    }
                    .pickerStyle(.menu)
                }

                Toggle("settings.shelf.dragStart", isOn: $prefs.showOnDragStart)
                    .disabled(prefs.showBehavior != .dragStarts)
                Toggle("settings.shelf.edgeTrigger", isOn: $prefs.showNearScreenEdge)
                    .disabled(prefs.showBehavior != .dragStarts)
                Toggle("settings.shelf.shake", isOn: $prefs.showOnShake)
                    .disabled(prefs.showBehavior != .dragStarts)
                Toggle("settings.shelf.holdFn", isOn: $shelfShortcut.showShelfWhileHoldingFn)
                Picker("settings.shake.sensitivity", selection: $prefs.shakeSensitivity) {
                    ForEach(ShakeSensitivity.allCases, id: \.self) { level in
                        Text(level.localizedTitle).tag(level)
                    }
                }
                .disabled(prefs.showBehavior != .dragStarts || !prefs.anyShelfShowsOnShake)
                Toggle("settings.notch.enabled", isOn: $prefs.dropToNotch)
                Text("settings.notch.help")
                    .font(.caption).foregroundStyle(.secondary)

            }
            .padding(.vertical, 8)
            .padding(.horizontal, 4)
        }
        pointerPlacementSettings
        PreferencesCard("settings.exclusions.title", symbol: "app.badge") {
            VStack(alignment: .leading, spacing: 8) {
                Text("settings.exclusions.help")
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
                        .accessibilityLabel(String(localized: "settings.exclusions.remove", defaultValue: "Remove \(prefs.excludedDragApps[id] ?? id)"))
                    }
                }
                Button("settings.exclusions.add", action: addExcludedDragApp)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
        }
        PreferencesCard("settings.drag.title", symbol: "hand.draw") {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("settings.cardSize")
                        .frame(width: 110, alignment: .leading)
                    Picker(String(), selection: $prefs.iconSize) {
                        ForEach(IconSize.allCases, id: \.self) { size in
                            Text(size.localizedTitle).tag(size)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Toggle("settings.drag.keep", isOn: $prefs.keepItemsAfterDrag)
                    .font(.system(size: 11))

                Text("settings.drag.retentionHelp")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .padding(.leading, 18)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 4)
        }
    }

    private var pointerPlacementSettings: some View {
        let distance = PreferencesStore.pointerShelfPresetDistance
        return PreferencesCard("settings.pointer.title", symbol: "cursorarrow") {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("settings.shelf.dragStart", isOn: $prefs.showPointerOnDragStart)
                    .disabled(prefs.showBehavior != .dragStarts)
                Toggle("settings.shelf.shake", isOn: $prefs.showNearPointerOnShake)
                    .disabled(prefs.showBehavior != .dragStarts)
                Toggle("settings.shelf.holdFn", isOn: $shelfShortcut.showPointerShelfWhileHoldingFn)
                Toggle("quick.show", isOn: $prefs.showQuickActions)
                if prefs.showQuickActions {
                    Text("quick.help").font(.caption).foregroundStyle(.secondary)
                }
                if (prefs.showOnDragStart && prefs.showPointerOnDragStart)
                    || (prefs.showOnShake && prefs.showNearPointerOnShake)
                    || (shelfShortcut.showShelfWhileHoldingFn && shelfShortcut.showPointerShelfWhileHoldingFn) {
                    Text("settings.pointer.priority")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    pointerPlacementPreset("shelf.position.above", x: 0, y: -distance)
                    pointerPlacementPreset("shelf.position.below", x: 0, y: distance)
                    pointerPlacementPreset("shelf.position.left", x: -distance, y: 0)
                    pointerPlacementPreset("shelf.position.right", x: distance, y: 0)
                }
                HStack(spacing: 16) {
                    LabeledContent("settings.pointer.x") {
                        TextField("settings.pointer.x", value: $prefs.pointerShelfOffsetX, format: .number.grouping(.never))
                            .labelsHidden()
                            .frame(width: 68)
                    }
                    .fixedSize()
                    LabeledContent("settings.pointer.y") {
                        TextField("settings.pointer.y", value: $prefs.pointerShelfOffsetY, format: .number.grouping(.never))
                            .labelsHidden()
                            .frame(width: 68)
                    }
                    .fixedSize()
                    Text("settings.pointer.points")
                        .foregroundStyle(.secondary)
                }
                Text("settings.pointer.offsetHelp")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
        }
    }

    private func pointerPlacementPreset(_ title: LocalizedStringKey, x: Int, y: Int) -> some View {
        Button(title) {
            prefs.pointerShelfOffsetX = x
            prefs.pointerShelfOffsetY = y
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
