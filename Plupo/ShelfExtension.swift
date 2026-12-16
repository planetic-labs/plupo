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

    enum Destination: String, Codable {
        case shelf, clipboard, discard

        @MainActor func deliver(_ cards: [ShelfItem], to board: NSPasteboard = .general) throws -> [ShelfItem] {
            guard self == .clipboard, !cards.isEmpty else { return self == .shelf ? cards : [] }
            let writers: [NSPasteboardWriting] = try cards.map { card in
                switch card.content {
                case .text(let text):
                    let item = NSPasteboardItem()
                    guard item.setString(text, forType: .string) else { throw ExtensionAPI.Failure.clipboard }
                    return item
                case .file(let url): return url as NSURL
                default: throw ExtensionAPI.Failure.response
                }
            }
            board.clearContents()
            guard board.writeObjects(writers) else { throw ExtensionAPI.Failure.clipboard }
            return []
        }
    }

    struct Settings: Codable {
        var enabled = true
        var name = ""
        var detail = ""
        var symbol = "terminal"
        var filter = Filter.all
        // Preserve the previous shelf/discard choice until the user picks a destination.
        var returnOutput = false
        private(set) var resultDestination: Destination?
        var destination: Destination {
            get { resultDestination ?? (returnOutput ? .shelf : .discard) }
            set { resultDestination = newValue }
        }
        // Settings saved before menu pinning have no value for this key.
        var pinned: Bool?
        var pinnedToMenu: Bool {
            get { pinned ?? false }
            set { pinned = newValue }
        }
    }

    let id: String
    let package: ExtensionAPI.Package
    let title: String
    let description: String
    var settings: Settings

    var name: String { settings.name.isEmpty ? title : settings.name }
    var detail: String { settings.detail.isEmpty ? description : settings.detail }
    var url: URL { package.executable.deletingLastPathComponent() }

    func matches(_ items: [ShelfItem]) -> Bool {
        settings.enabled && ExtensionAPI.requirement(package.manifest.minimumAppVersion) == nil && !items.isEmpty && items.count <= 100 &&
            items.allSatisfy { package.manifest.accepts($0) && settings.filter.accepts($0) }
    }

    private var key: String { "shelfExtension.v1." + id }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(settings), forKey: key)
    }

    func clearSettings(from defaults: UserDefaults) {
        defaults.removeObject(forKey: key)
    }

    static func catalog(scripts: [URL] = ShelfUserAction.installedActions(),
                        defaults: UserDefaults = .standard) -> [Self] {
        let local = scripts.compactMap { url -> Self? in
            guard let package = try? ExtensionAPI.Package(url) else { return nil }
            let spec = package.manifest
            let info = [spec.description, spec.author, spec.version].compactMap { $0 }.joined(separator: " · ")
            let symbol = spec.icon.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil ? nil : $0 }
            return Self(id: "package." + spec.id, package: package, title: spec.name, description: info,
                        settings: Settings(enabled: false, symbol: symbol ?? "terminal", returnOutput: spec.output != "none"))
        }
        let counts = Dictionary(grouping: local, by: \.id)
        return local.filter { counts[$0.id, default: []].count <= 1 }.map { entry in
            var result = entry
            if let data = defaults.data(forKey: entry.key),
               let saved = try? JSONDecoder().decode(Settings.self, from: data) {
                result.settings = saved
            }
            return result
        }
    }

    @MainActor func run(on items: [ShelfItem]) async throws -> [ShelfItem] {
        guard matches(items) else { throw CocoaError(.fileReadUnsupportedScheme) }
        let sources = items.compactMap(\.exportSource)
        guard items.count == sources.count else { throw CocoaError(.fileReadNoSuchFile) }
        guard ShelfUserAction.isInstalledAction(url) else { throw CocoaError(.fileReadNoPermission) }
        let cards = try await ExtensionAPI.run(package, items: items, sources: sources)
        return try settings.destination.deliver(cards)
    }
}
