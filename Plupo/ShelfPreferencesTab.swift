import SwiftUI
import UniformTypeIdentifiers

struct ShelfPreferencesTab: View {
    @ObservedObject var prefs: PreferencesStore
    @ObservedObject var shelfShortcut: ShelfShortcut

    var body: some View {
        GroupBox(label: Text("Side Shelf").font(.system(size: 11, weight: .bold))) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Screen Edge:")
                        .frame(width: 110, alignment: .leading)
                    Picker("", selection: $prefs.position) {
                        ForEach(ShelfPosition.allCases, id: \.self) { pos in
                            Text(pos.localizedTitle).tag(pos)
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
                        Text(level.localizedTitle).tag(level)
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
                            Text(size.localizedTitle).tag(size)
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
