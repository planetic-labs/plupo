import SwiftUI

struct ExtensionPreferencesTab: View {
    @State private var browsing = false
    @State private var catalog = ExtensionCatalog.cached()
    @State private var busy = false
    @State private var entries: [ShelfExtension] = []
    @State private var editing: ShelfExtension?
    @State private var help = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("settings.tab.extensions", selection: $browsing) {
                    Text("extensions.local").tag(false)
                    Text("catalog.browse").tag(true)
                }.pickerStyle(.segmented).labelsHidden().disabled(busy)
                .onChange(of: browsing) { _, show in
                    error = nil
                    if show { refresh() }
                }
                Spacer()
                Label("extensions.experimental", systemImage: "flask")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.secondary.opacity(0.1), in: Capsule())
            }
            HStack {
                Button("extensions.install") { install() }
                Button("actions.folder.open") {
                    do { try ShelfUserAction.openDirectory() }
                    catch { self.error = error.localizedDescription }
                }
                Spacer()
                Button { help.toggle() } label: { Image(systemName: "questionmark.circle") }
                    .accessibilityLabel("extensions.api.help")
                    .popover(isPresented: $help) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("extensions.api.help").font(.headline)
                            Text("extensions.api.package")
                            Text("extensions.api.input")
                            Text(verbatim: #"{"apiVersion":1,"items":[{"type":"file","path":"/tmp/a"}]}"#)
                                .font(.system(.caption, design: .monospaced))
                            Text("extensions.api.output")
                            Text(verbatim: #"{"status":"success","items":[{"type":"text","text":"Hello"}]}"#)
                                .font(.system(.caption, design: .monospaced))
                        }.frame(width: 350).padding().textSelection(.enabled)
                    }
                if busy { ProgressView().controlSize(.small) }
                Button { refresh() } label: { Image(systemName: "arrow.clockwise") }
                    .help("extensions.refresh")
                    .accessibilityLabel("extensions.refresh")
            }
            .disabled(busy)
            Text("extensions.trust").font(.caption).foregroundStyle(.secondary)
            if let error { Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
            if browsing {
                GroupBox { browser }
            } else if entries.isEmpty {
                Text("extensions.empty").font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
            } else {
                GroupBox { rows }
            }
        }
        .onAppear { reload() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in reload() }
        .sheet(item: $editing) { entry in
            ExtensionEditor(entry: entry) { updated in
                updated.save()
                reload()
            }
        }
    }

    private var rows: some View {
        ForEach(entries) { entry in
            HStack(spacing: 10) {
                Image(systemName: entry.settings.symbol).font(.title2).frame(width: 26).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: entry.name).fontWeight(.medium).lineLimit(1)
                    if let requirement = ExtensionAPI.requirement(entry.package.manifest.minimumAppVersion) {
                        Text(verbatim: requirement.localizedDescription).font(.caption).foregroundStyle(.secondary)
                    }
                    if entry.profileID != nil { Label { Text(verbatim: entry.title) } icon: { Image(systemName: "arrow.turn.down.right") }.font(.caption).foregroundStyle(.secondary) }
                    Text(verbatim: entry.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
                Group {
                    if entry.profileID == nil {
                        Button { editing = entry.newProfile() } label: { Image(systemName: "plus") }
                            .help("profiles.add").accessibilityLabel("profiles.add")
                    }
                    Button { NSWorkspace.shared.activateFileViewerSelecting([entry.url]) } label: {
                        Image(systemName: "folder")
                    }.help("extensions.reveal").accessibilityLabel("extensions.reveal")
                    Button { remove(entry) } label: { Image(systemName: "trash") }
                        .help("catalog.remove").accessibilityLabel("catalog.remove")
                    Button { editing = entry } label: { Image(systemName: "gearshape") }
                        .help("extensions.edit").accessibilityLabel("extensions.edit")
                }
                Toggle(isOn: Binding(get: { entry.settings.pinnedToMenu }, set: { pinned in
                    var updated = entry
                    updated.settings.pinnedToMenu = pinned
                    updated.save()
                    reload()
                })) {
                    Image(systemName: entry.settings.pinnedToMenu ? "pin.fill" : "pin")
                }
                .toggleStyle(.button)
                .help("extensions.pin")
                .accessibilityLabel("extensions.pin")
                Toggle(isOn: Binding(get: { entry.settings.enabled }, set: { enabled in
                    var updated = entry
                    updated.settings.enabled = enabled
                    updated.save()
                    reload()
                })) { Text(verbatim: entry.name) }.labelsHidden().toggleStyle(.switch).controlSize(.small)
                    .disabled(ExtensionAPI.requirement(entry.package.manifest.minimumAppVersion) != nil)
            }.padding(6)
        }
    }

    private var browser: some View {
        ForEach(catalog) { item in
            let existing = entries.first { $0.package.manifest.id == item.id }
            HStack(spacing: 10) {
                Image(systemName: item.icon).font(.title2).frame(width: 26).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: item.name).fontWeight(.medium)
                    Text(verbatim: item.description).font(.callout)
                    Text(verbatim: [item.author, item.version, item.entrypoint].joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let requirement = ExtensionAPI.requirement(item.minimumAppVersion) {
                    Text(verbatim: requirement.localizedDescription).font(.caption).foregroundStyle(.secondary)
                } else if let existing, !item.newer(than: existing.package.manifest.version) {
                    Text("extensions.local").font(.caption).foregroundStyle(.secondary)
                } else {
                    Button(existing == nil ? LocalizedStringKey("extensions.confirm") : LocalizedStringKey("catalog.update")) {
                        download(item, replacing: existing)
                    }.disabled(busy)
                }
            }.padding(6)
        }
    }

    private func refresh() {
        reload()
        guard browsing, !busy else { return }
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do { catalog = try await ExtensionCatalog.refresh() }
            catch {
                self.error = catalog.isEmpty ? error.localizedDescription :
                    String(localized: "catalog.cached", defaultValue: "Refresh failed. Showing the last verified catalog.")
            }
        }
    }

    private func download(_ requested: ExtensionCatalog.Entry, replacing old: ShelfExtension?) {
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                let (item, source) = try await ExtensionCatalog.downloadCurrent(requested) { catalog = $0 }
                defer { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }
                let message = String(localized: "catalog.consent", defaultValue: "Install \(item.name) \(item.version) by \(item.author)? Extensions can modify original files. Updating replaces the installed package and its local edits. Confirm the Application Scripts folder.")
                guard let folder = ShelfUserAction.directory else { throw CocoaError(.fileNoSuchFile) }
                do {
                    let installed = try ExtensionInstallAccess(directory: folder).perform(choose: { authorize(message) }) {
                        try ShelfUserAction.install(source, in: $0, replacing: old?.url)
                    }
                    guard installed else { return }
                } catch {
                    // Finder can finish an installation if the sandbox refuses the copy.
                    guard ExtensionInstallAccess.denied(error) else { throw error }
                    let parent = URL.cachesDirectory.appendingPathComponent(UUID().uuidString)
                    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
                    let target = parent.appendingPathComponent(old?.url.lastPathComponent ?? source.lastPathComponent)
                    try FileManager.default.copyItem(at: source, to: target)
                    NSWorkspace.shared.activateFileViewerSelecting([target])
                    NSWorkspace.shared.open(folder)
                    self.error = String(localized: "catalog.finder", defaultValue: "Copy the verified package into the Application Scripts folder in Finder to finish installation.")
                    return
                }
                reload()
                browsing = false
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func confirmRemoval(_ entry: ShelfExtension) -> ExtensionInstallAccess.RemovalChoice {
        let alert = NSAlert()
        alert.messageText = String(localized: "extensions.remove.title", defaultValue: "Move “\(entry.name)” to the Trash?")
        alert.informativeText = String(localized: "extensions.remove.detail", defaultValue: "This removes all profiles for this extension. Clear the checkbox to keep their settings, data and Keychain secrets for reinstall.")
        let checkbox = NSButton(checkboxWithTitle: String(localized: "extensions.remove.data", defaultValue: "Also delete extension data"), target: nil, action: nil)
        checkbox.state = .on
        checkbox.sizeToFit()
        alert.accessoryView = checkbox
        alert.addButton(withTitle: String(localized: "catalog.remove", defaultValue: "Move to Trash")).hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "extensions.cancel", defaultValue: "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return .cancel }
        return checkbox.state == .on ? .trashData : .keepData
    }

    private func remove(_ entry: ShelfExtension) {
        if entry.profileID != nil {
            let alert = NSAlert()
            alert.messageText = String(localized: "profiles.remove", defaultValue: "Delete the profile “\(entry.name)”?")
            alert.informativeText = String(localized: "profiles.detail", defaultValue: "This deletes only this profile’s settings, secrets and data. The extension and other profiles stay installed.")
            alert.addButton(withTitle: String(localized: "profiles.delete", defaultValue: "Delete Profile")).hasDestructiveAction = true
            alert.addButton(withTitle: String(localized: "extensions.cancel", defaultValue: "Cancel"))
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            do { try entry.deleteProfile(); reload() } catch { self.error = error.localizedDescription }
            return
        }
        let prompt = String(localized: "catalog.trash", defaultValue: "Move \(entry.url.lastPathComponent) to the Trash? Select the Application Scripts folder to confirm.")
        error = nil
        do {
            guard let directory = ShelfUserAction.directory else { throw CocoaError(.fileNoSuchFile) }
            let removed = try ExtensionInstallAccess(directory: directory).remove(entry, confirm: { confirmRemoval(entry) }, choose: {
                authorize(prompt, removing: true)
            })
            if removed { reload() }
        } catch {
            reload()
            if FileManager.default.fileExists(atPath: entry.url.path) {
                self.error = error.localizedDescription
                NSWorkspace.shared.activateFileViewerSelecting([entry.url])
            } else {
                self.error = String(localized: "extensions.remove.partial", defaultValue: "The extension was removed, but its saved data could not be moved to the Trash.")
            }
        }
    }

    private func reload() { entries = ShelfExtension.catalog() }

    private func authorize(_ message: String, removing: Bool = false) -> URL? {
        guard let directory = ShelfUserAction.directory else {
            error = CocoaError(.fileNoSuchFile).localizedDescription
            return nil
        }
        // The sandbox grants read access to Application Scripts. Ask the user for write access explicitly.
        let destination = NSOpenPanel()
        destination.canChooseFiles = false
        destination.canChooseDirectories = true
        destination.canCreateDirectories = !removing
        destination.directoryURL = directory
        destination.prompt = removing ? String(localized: "catalog.remove", defaultValue: "Move to Trash") : String(localized: "extensions.confirm", defaultValue: "Install")
        destination.message = message + "\n\n" + String(localized: "extensions.rememberAccess", defaultValue: "Plupo will remember this folder to install, update and remove extensions.")
        guard destination.runModal() == .OK, let folder = destination.url else { return nil }
        guard folder.resolvingSymlinksInPath().path == directory.resolvingSymlinksInPath().path else {
            error = directory.path
            return nil
        }
        return folder
    }

    private func install() {
        error = nil
        let picker = NSOpenPanel()
        picker.message = String(localized: "extensions.pick", defaultValue: "Choose a .plupoextension folder containing manifest.json.")
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        guard picker.runModal() == .OK, let source = picker.url else { return }
        let access = ScopedFileAccess([source])
        defer { withExtendedLifetime(access) {} }
        do {
            let package = try ExtensionAPI.Package(source)
            if let error = ExtensionAPI.requirement(package.manifest.minimumAppVersion) { throw error }
            guard !entries.contains(where: { $0.package.manifest.id == package.manifest.id }) else {
                error = String(localized: "extensions.api.duplicate", defaultValue: "An extension with this ID is already installed.")
                return
            }
        } catch {
            self.error = error.localizedDescription
            return
        }
        guard let directory = ShelfUserAction.directory else { return }
        let message = String(localized: "extensions.authorize", defaultValue: "Install “\(source.lastPathComponent)”? Only install trusted actions. They can change original files. Select or create this folder: \(directory.path)")
        do {
            let installed = try ExtensionInstallAccess(directory: directory).perform(choose: { authorize(message) }) {
                try ShelfUserAction.install(source, in: $0)
            }
            if installed { reload() }
        } catch {
            self.error = error.localizedDescription + " " + String(localized: "extensions.fallback", defaultValue: "You can also copy the action into the scripts folder in Finder.")
        }
    }
}

private struct ExtensionEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var entry: ShelfExtension
    let save: (ShelfExtension) -> Void

    private var icons: [String] {
        let options = ["terminal", "gearshape.2", "photo", "doc", "archivebox", "cloud", "wand.and.stars"]
        guard let icon = entry.package.manifest.icon, !options.contains(icon),
              NSImage(systemSymbolName: icon, accessibilityDescription: nil) != nil else { return options }
        return options + [icon]
    }

    @State private var edits = [String: String]()
    @State private var failure: String?
    @State private var loaded = false
    private var fields: [ExtensionSettings.Field] { entry.package.manifest.fields }
    private var store: ExtensionSettings.Store { .init(id: entry.storageID) }

    @ViewBuilder private func control(_ field: ExtensionSettings.Field) -> some View {
        let value = Binding(get: { edits[field.key] ?? field.initial }, set: { edits[field.key] = $0 })
        let label = Text(verbatim: field.label + (field.required == true ? " *" : ""))
        switch field.type {
        case .string, .number:
            TextField(text: value) { label }
        case .password:
            SecureField(text: value) { label }
        case .boolean:
            Toggle(isOn: Binding(get: { value.wrappedValue == "true" },
                                 set: { value.wrappedValue = String($0) })) { label }
        case .select:
            Picker(selection: value) {
                Text("extensions.fields.none").tag("")
                ForEach(field.options ?? [], id: \.self) { Text(verbatim: $0).tag($0) }
            } label: { label }
        case .multiline:
            LabeledContent {
                TextEditor(text: value).frame(height: 76).border(.secondary.opacity(0.3))
                    .accessibilityLabel(label)
            } label: { label }
        case .directory, .file:
            LabeledContent {
                HStack {
                    Text(verbatim: value.wrappedValue).lineLimit(1).truncationMode(.middle)
                        .help(Text(verbatim: value.wrappedValue))
                    Button("extensions.fields.choose") {
                        let panel = NSOpenPanel()
                        panel.canChooseDirectories = field.type == .directory
                        panel.canChooseFiles = field.type == .file
                        if panel.runModal() == .OK, let url = panel.url { value.wrappedValue = url.path }
                    }
                    if !value.wrappedValue.isEmpty {
                        Button("extensions.fields.clear") { value.wrappedValue = "" }
                    }
                }
            } label: { label }
        }
    }

    private var form: some View {
        Form {
            if entry.profileID != nil { Text("profiles.hint").font(.caption).foregroundStyle(.secondary) }
            TextField("extensions.name", text: $entry.settings.name, prompt: Text(verbatim: entry.title))
            TextField("extensions.description", text: $entry.settings.detail)
            Picker("extensions.icon", selection: $entry.settings.symbol) {
                ForEach(icons, id: \.self) {
                    Image(systemName: $0).tag($0)
                }
            }.pickerStyle(.segmented)
            Picker("extensions.filter", selection: $entry.settings.filter) {
                ForEach(ShelfExtension.Filter.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            if entry.package.manifest.output != "none" {
                Picker("extensions.output", selection: $entry.settings.destination) {
                    Text("extensions.output.shelf").tag(ShelfExtension.Destination.shelf)
                    Text("extensions.output.clipboard").tag(ShelfExtension.Destination.clipboard)
                    Text("extensions.output.discard").tag(ShelfExtension.Destination.discard)
                }
            }
            Text("extensions.api.filter").font(.caption).foregroundStyle(.secondary)
            if !fields.isEmpty {
                Divider()
                Text("extensions.fields.notice").font(.caption).foregroundStyle(.secondary)
                if fields.contains(where: { $0.type == .password }) {
                    Text("extensions.fields.secret").font(.caption)
                }
                ForEach(fields) { field in control(field) }
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(verbatim: entry.description).font(.headline).lineLimit(1)
            if fields.isEmpty {
                form
            } else {
                ScrollView { form.padding(5) }.frame(height: 340)
            }
            if let failure { Text(verbatim: failure).font(.caption).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("extensions.cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("extensions.save") {
                    entry.settings.name = entry.settings.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    do {
                        if !fields.isEmpty { try store.save(fields, edits: edits) }
                    } catch {
                        failure = error.localizedDescription
                        return
                    }
                    save(entry)
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(!loaded || (entry.profileID != nil && entry.settings.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            }
        }.padding(20).frame(width: fields.isEmpty ? 450 : 520)
        .onAppear {
            guard !loaded else { return }
            do {
                edits = try store.draft(fields)
                loaded = true
            } catch { failure = error.localizedDescription }
        }
    }
}
