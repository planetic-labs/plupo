import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ShelfExtension: Identifiable {
    enum Filter: String, Codable, CaseIterable {
        case all, files, folders, images, pdf, text, links

        var label: LocalizedStringKey {
            switch self {
            case .all: "extensions.filter.all"
            case .files: "extensions.filter.files"
            case .folders: "extensions.filter.folders"
            case .images: "extensions.filter.images"
            case .pdf: "extensions.filter.pdf"
            case .text: "extensions.filter.text"
            case .links: "extensions.filter.links"
            }
        }

        func accepts(_ item: ShelfItem) -> Bool {
            switch item.content {
            case .unavailableFile: return false
            case .image: return self == .all || self == .images
            case .text: return self == .all || self == .text
            case .link: return self == .all || self == .links
            case .file(let url):
                if self == .all { return true }
                let folder = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
                if folder { return self == .folders }
                if self == .files { return true }
                guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
                return (self == .images && type.conforms(to: .image))
                    || (self == .pdf && type.conforms(to: .pdf))
                    || (self == .text && type.conforms(to: .text))
            }
        }
    }

    typealias Destination = ExtensionAPI.Destination

    struct Settings: Codable {
        var enabled = true
        var name = ""
        var detail = ""
        var symbol = "terminal"
        var filter = Filter.all
        var resultDestination: Destination?
        var pinned: Bool?
        var actionPins: [String: Bool] = [:]
        var actionEnabled: [String: Bool] = [:]
        var actionDestinations: [String: Destination] = [:]
        var destination: Destination {
            get { resultDestination ?? .shelf }
            set { resultDestination = newValue }
        }
        var pinnedToMenu: Bool {
            get { pinned ?? false }
            set { pinned = newValue }
        }

        static func load(_ data: Data) -> Self? {
            try? JSONDecoder().decode(Self.self, from: data)
        }
    }

    var command: ExtensionAPI.Action?
    var commands: [Self] {
        guard package.manifest.actions != nil else { return [self] }
        return package.manifest.commands().compactMap { action in
            guard settings.actionEnabled[action.id] != false else { return nil }
            var copy = self
            copy.command = action
            return copy
        }
    }
    var selection: ExtensionAPI.Selection { package.manifest.rules(for: command).input }
    var actionTitle: String {
        guard let command else { return name }
        return settings.name.isEmpty ? command.name : command.name + " · " + name
    }
    var isPinned: Bool {
        guard let command else { return settings.pinnedToMenu }
        return settings.actionPins[command.id] ?? settings.pinnedToMenu
    }
    func destination(for command: ExtensionAPI.Action?) -> Destination {
        let preference = if let command { settings.actionDestinations[command.id] } else { settings.resultDestination }
        return package.manifest.rules(for: command).destination(preference: preference)
    }

    var profileID: UUID?
    var storageID: String { profile.storageID(for: package.manifest.id) }
    var id: String { "package." + storageID + (command.map { ":" + $0.id } ?? "") }
    private var profilesKey: String { "extensions.profiles." + package.manifest.id }
    var profile: ExtensionAPI.Profile {
        .init(id: profileID?.uuidString ?? "default", name: name,
              destination: destination(for: command))
    }

    func newProfile() -> Self {
        var action = self
        action.profileID = UUID()
        action.settings = Settings(enabled: true, symbol: settings.symbol)
        return action
    }

    func profiles(in defaults: UserDefaults) -> [Self] {
        let ids = defaults.stringArray(forKey: profilesKey) ?? []
        var seen = Set<UUID>()
        return ids.compactMap { raw in
            guard let uuid = UUID(uuidString: raw), seen.insert(uuid).inserted else { return nil }
            var action = self
            action.profileID = uuid
            guard let data = defaults.data(forKey: action.key),
                  let saved = Settings.load(data) else { return nil }
            action.settings = saved
            return action
        }
    }

    func deleteProfile(in defaults: UserDefaults = .standard, dataRoot: URL = ExtensionAPI.defaultDataRoot,
                       trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) throws {
        guard let profileID else { throw ExtensionAPI.Failure.invalid }
        let folder = ExtensionAPI.dataURL(for: storageID, in: dataRoot)
        if FileManager.default.fileExists(atPath: folder.path) {
            guard try dataRoot.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else { throw ExtensionAPI.Failure.invalid }
            try trash(folder)
        }
        try ExtensionSettings.Store(id: storageID, defaults: defaults).remove(keepingData: false)
        clearSettings(from: defaults)
        defaults.set((defaults.stringArray(forKey: profilesKey) ?? []).filter { $0 != profileID.uuidString }, forKey: profilesKey)
    }

    let package: ExtensionAPI.Package
    let owner: ExtensionInstallations.Owner
    let installationStatus: ExtensionInstallations.Status
    var available: Bool {
        installationStatus == .ready && ExtensionAPI.requirement(package.manifest.minimumAppVersion) == nil
    }
    let title: String
    let description: String
    var settings: Settings

    var name: String { settings.name.isEmpty ? title : settings.name }
    var detail: String { command?.description ?? (settings.detail.isEmpty ? description : settings.detail) }
    var url: URL { package.executable.deletingLastPathComponent() }

    func matches(_ items: [ShelfItem]) -> Bool {
        settings.enabled && available && selection.allows(items.count) &&
            items.allSatisfy { package.manifest.accepts($0, selection: selection) && settings.filter.accepts($0) }
    }

    private var key: String { "shelfExtension.v1." + id }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(settings), forKey: key)
        if let profileID {
            var ids = defaults.stringArray(forKey: profilesKey) ?? []
            if !ids.contains(profileID.uuidString) {
                ids.append(profileID.uuidString)
                defaults.set(ids, forKey: profilesKey)
            }
        }
    }

    func clearSettings(from defaults: UserDefaults) {
        defaults.removeObject(forKey: key)
    }

    static func catalog(scripts: [URL] = ShelfUserAction.installedActions(),
                        defaults: UserDefaults = .standard) -> [Self] {
        let installations = ExtensionInstallations(defaults: defaults)
        let local = scripts.compactMap { url -> Self? in
            guard let package = try? ExtensionAPI.Package(url) else { return nil }
            let spec = package.manifest
            let info = [spec.displayDescription, spec.author, spec.version].compactMap { $0 }.joined(separator: " · ")
            let symbol = spec.icon.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil ? nil : $0 }
            let owner = installations.owner(of: spec.id)
            guard owner != .unregistered else { return nil }
            return Self(package: package, owner: owner,
                        installationStatus: installations.status(owner, adapter: package), title: spec.displayName, description: info,
                        settings: Settings(enabled: false, symbol: symbol ?? "terminal"))
        }
        let counts = Dictionary(grouping: local, by: \.id)
        return local.filter { counts[$0.id, default: []].count <= 1 }.map { entry in
            guard entry.installationStatus == .ready else { return entry }
            var result = entry
            if let data = defaults.data(forKey: entry.key),
               let saved = Settings.load(data) {
                result.settings = saved
            }
            return result
        }.flatMap { [$0] + ($0.installationStatus == .ready ? $0.profiles(in: defaults) : []) }
    }

    func validateInstallation() throws {
        let current = try ExtensionAPI.Package(url)
        guard current.fingerprint == package.fingerprint,
              ExtensionInstallations(defaults: .standard).status(owner, adapter: current) == .ready
        else { throw CocoaError(.fileReadNoPermission) }
    }

    @MainActor func run(on items: [ShelfItem], source: ExtensionAPI.Source = .shelf, parameters: [String: String] = [:], context: ActionContext) async throws -> [ShelfItem] {
        guard matches(items) else { throw CocoaError(.fileReadUnsupportedScheme) }
        guard ExtensionInstallations(defaults: .standard).owner(of: package.manifest.id) == owner,
              installationStatus == .ready,
              ShelfUserAction.isInstalledAction(url) else { throw CocoaError(.fileReadNoPermission) }
        let cards = try await ExtensionAPI.run(package, items: items, actionID: command?.id ?? "default",
                                               parameters: parameters, source: source, profile: profile, context: context, validateInstallation: validateInstallation)
        try Task.checkCancellation()
        let output = try profile.destination.deliver(cards)
        if profile.destination == .clipboard && !cards.isEmpty { context.copied() }
        return output
    }
}

extension ExtensionAPI.Destination {
    @MainActor func deliver(_ cards: [ShelfItem], to board: NSPasteboard = .general) throws -> [ShelfItem] {
        guard self == .clipboard, !cards.isEmpty else { return self == .shelf ? cards : [] }
        let writers: [NSPasteboardWriting] = try cards.map { card in
            switch card.content {
            case .text(let text):
                let item = NSPasteboardItem()
                guard item.setString(text, forType: .string) else { throw ExtensionAPI.Failure.clipboard }
                return item
            case .file(let url): return url as NSURL
            case .link(let url, _): return url as NSURL
            default: throw ExtensionAPI.Failure.response
            }
        }
        board.clearContents()
        guard board.writeObjects(writers) else { throw ExtensionAPI.Failure.clipboard }
        for card in cards {
            if case .file(let url) = card.content { PlupoTemporaryFiles.handedOff(url) }
        }
        return []
    }
}
