import SwiftUI
import UniformTypeIdentifiers

enum QuickAction: Identifiable {
    case zip, paths, pdf, plugin(ShelfExtension)

    static func available() -> [Self] {
        [.zip, .paths, .pdf] + ShelfExtension.catalog().filter {
            $0.settings.enabled && $0.available
        }.flatMap(\.commands).map(Self.plugin)
    }

    var id: String {
        switch self {
        case .zip: "zip"
        case .paths: "paths"
        case .pdf: "pdf"
        case .plugin(let entry): entry.id
        }
    }

    var title: String {
        switch self {
        case .zip: String(localized: "archive.create", defaultValue: "Create ZIP")
        case .paths: String(localized: "files.copyPath", defaultValue: "Copy Path")
        case .pdf: String(localized: "images.pdf.create", defaultValue: "Create PDF")
        case .plugin(let entry): entry.actionTitle
        }
    }

    var symbol: String {
        switch self {
        case .zip: "archivebox"
        case .paths: "doc.on.doc"
        case .pdf: "doc.richtext"
        case .plugin(let entry): entry.command?.icon ?? entry.settings.symbol
        }
    }

    func accepts(_ items: [ShelfItem]) -> Bool {
        guard !items.isEmpty, items.allSatisfy({ $0.exportSource != nil }) else { return false }
        switch self {
        case .zip: return true
        case .paths: return items.allSatisfy { if case .file = $0.content { return true }; return false }
        case .pdf: return items.allSatisfy(ShelfImageAction.supports)
        case .plugin(let entry): return entry.matches(items)
        }
    }

    // Use advertised types only. Do not fetch a promised file or text during hover.
    func mightAccept(_ types: [NSPasteboard.PasteboardType]) -> Bool {
        guard !types.isEmpty else { return true }
        let offered = types.compactMap { UTType($0.rawValue) }
        let file = types.contains(.fileURL)
        let image = offered.contains { $0.conforms(to: .image) }
        let text = offered.contains { $0.conforms(to: .text) }
        let link = types.contains(.URL)
        guard file || image || text || link else { return true }
        switch self {
        case .zip: return true
        case .paths: return file
        case .pdf: return file || image
        case .plugin(let entry):
            let allowed = entry.selection.types
            let filter = entry.settings.filter
            if file {
                return allowed.contains(.file) || allowed.contains(.folder) || allowed.contains(.pdf) || allowed.contains(.image)
            }
            if image && allowed.contains(.image) && (filter == .all || filter == .images) { return true }
            if text && allowed.contains(.text) && (filter == .all || filter == .text) { return true }
            return link && allowed.contains(.link) && (filter == .all || filter == .links)
        }
    }

    @MainActor func job(holding selection: [ShelfItem] = [], source: ExtensionAPI.Source = .shelf, input: @escaping @MainActor () async throws -> [ShelfItem]) -> ShelfOperations.Job {
        let external: Bool
        if case .plugin = self { external = true } else { external = false }
        let inputs = ShelfOperations.Inputs(selection)
        return .init(inputs: inputs, title: title, symbol: symbol, external: external) { context in
            let items = try await input()
            inputs.items = items
            try Task.checkCancellation()
            return try await run(items, source: source, context: context)
        }
    }

    @MainActor func run(_ items: [ShelfItem], source: ExtensionAPI.Source = .shelf, context: ActionContext) async throws -> [ShelfItem] {
        guard accepts(items) else { throw CocoaError(.fileReadUnsupportedScheme) }
        switch self {
        case .plugin(let entry):
            let fields = entry.command?.parameters ?? entry.package.manifest.commands().first?.parameters ?? []
            let parameters = try await ExtensionParameterPrompt.request(title: entry.actionTitle, fields: fields)
            try Task.checkCancellation()
            guard let current = ShelfExtension.catalog().flatMap(\.commands).first(where: { $0.id == entry.id }),
                  current.owner == entry.owner, current.package.manifest == entry.package.manifest else { throw ExtensionAPI.Failure.invalid }
            return try await current.run(on: items, source: source, parameters: parameters, context: context)
        case .zip:
            let sources = items.compactMap(\.exportSource)
            let url = try await context.worker {
                try PlupoTemporaryFiles.createZIP(from: sources.map { try $0.prepare(forArchive: true) }, context: context)
            }
            return [ShelfItem(content: .file(url))]
        case .paths:
            let paths = items.compactMap { item -> String? in
                guard case .file(let url) = item.content else { return nil }
                return url.path
            }
            NSPasteboard.general.clearContents()
            guard NSPasteboard.general.setString(paths.joined(separator: "\n"), forType: .string) else {
                throw ExtensionAPI.Failure.clipboard
            }
            for item in items {
                if case .file(let url) = item.content { PlupoTemporaryFiles.handedOff(url) }
            }
            context.copied()
            return []
        case .pdf:
            let result = try await context.worker { try ShelfImageAction.pdf.run(items, context: context) }
            if let error = result.errors.first { throw ShelfImageAction.Failure(error) }
            return result.files.map { ShelfItem(content: .file($0)) }
        }
    }
}

extension ShelfViewModel {
    @discardableResult
    func enqueueDrop(_ providers: [NSItemProvider], action: QuickAction) -> Bool {
        guard let input = actionInput(providers) else {
            reportDropError(String(localized: "operations.unsupported", defaultValue: "Could not load the complete selection."))
            onDropFinished?()
            return false
        }
        operations.submit(action.job(source: .quickAction) { try await input() })
        return true
    }
}

struct QuickActionPanel: View {
    let actions: [QuickAction]
    let offeredTypes: [[NSPasteboard.PasteboardType]]
    let above: Bool
    let expanded: Bool
    let expand: () -> Void
    let drop: (QuickAction, [NSItemProvider]) -> Bool
    @State private var hovering = false

    static func frame(anchor: CGRect, screen: CGRect, count: Int) -> (CGRect, Bool) {
        let below = anchor.minY - screen.minY - 5
        let above = screen.maxY - anchor.maxY - 5
        let flip = below < 120 && above > below
        let height: CGFloat = count == 0 ? 30 : CGFloat(40 + 72 * min(4, (count + 2) / 3))
        let h = min(height, flip ? above : below)
        let w = min(screen.width, count == 0 ? anchor.width : 282)
        return (CGRect(x: max(screen.minX, min(screen.maxX - w, anchor.midX - w / 2)),
                       y: flip ? anchor.maxY + 5 : anchor.minY - 5 - h, width: w, height: h), flip)
    }

    var body: some View {
        VStack(spacing: 0) {
            if expanded && above { grid }
            HStack(spacing: 6) {
                Image(systemName: "bolt.fill").foregroundStyle(hovering ? Color.accentColor : .primary)
                if expanded { Text("quick.title") }
                Image(systemName: above ? "chevron.up" : "chevron.down").font(.caption2)
            }
            .font(.system(size: 12, weight: .semibold))
            .frame(maxWidth: .infinity).frame(height: 30).contentShape(Rectangle())
            .accessibilityLabel("quick.title")
            .onDrop(of: ShelfImportPolicy.shelfTypes, isTargeted: $hovering) { _ in false }
            .task(id: hovering) {
                guard hovering, !expanded else { return }
                try? await Task.sleep(for: .milliseconds(250))
                if !Task.isCancelled && hovering { expand() }
            }
            if expanded && !above { grid }
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.13)).allowsHitTesting(false))
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
                ForEach(actions) { action in
                    let compatible = offeredTypes.allSatisfy { action.mightAccept($0) }
                    ActionTile(action: action, drop: drop)
                        .opacity(compatible ? 1 : 0.35)
                        .allowsHitTesting(compatible)
                }
            }.padding(.horizontal, 6).padding(.vertical, 4)
        }
    }

    private struct ActionTile: View {
        let action: QuickAction
        let drop: (QuickAction, [NSItemProvider]) -> Bool
        @State private var targeted = false

        var body: some View {
            VStack(spacing: 5) {
                Image(systemName: action.symbol).font(.system(size: 18))
                Text(verbatim: action.title).font(.caption).lineLimit(2).multilineTextAlignment(.center)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity).frame(height: 68)
            .foregroundStyle(targeted ? Color.white : Color.primary)
            .background(targeted ? Color.accentColor : Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
            .onDrop(of: ShelfImportPolicy.shelfTypes, isTargeted: $targeted) { drop(action, $0) }
        }
    }
}
