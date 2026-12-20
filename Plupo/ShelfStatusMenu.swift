import AppKit
import UniformTypeIdentifiers
import QuickLookThumbnailing

@MainActor final class ShelfStatusMenu: NSObject, NSMenuDelegate {
    weak var anchor: NSMenuItem?
    var clipboardHistoryItem: (() -> NSMenuItem?)?
    private var dynamicItems: [NSMenuItem] = []
    private let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.doesRelativeDateFormatting = true
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter
    }()

    func menuNeedsUpdate(_ menu: NSMenu) {
        let free = try? PlupoTemporaryFiles.directory.deletingLastPathComponent()
            .resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
        update(menu, items: WindowManager.shared.shelfViewModel.fileHistory, availableBytes: free)
    }

    func update(_ menu: NSMenu, items: [ShelfItem], availableBytes: Int?) {
        guard let anchor else { return }
        for item in dynamicItems where item.menu === menu { menu.removeItem(item) }
        dynamicItems.removeAll()
        func insert(_ item: NSMenuItem) {
            menu.insertItem(item, at: menu.index(of: anchor))
            dynamicItems.append(item)
        }

        if let availableBytes, availableBytes < 2_000_000_000 {
            insert(.separator())
            let warning = NSMenuItem(title: String(localized: "status.lowDisk"), action: #selector(manageFiles), keyEquivalent: "")
            warning.target = self
            warning.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(paletteColors: [.systemRed]))
            let help = String(localized: "status.lowDisk.help")
            if #available(macOS 14.4, *) { warning.subtitle = help }
            warning.toolTip = help
            warning.preferVisibleImage()
            insert(warning)
        }

        // Newest entries first, with one selectable row per stack.
        let files = items.reversed().filter {
            switch $0.content {
            case .file, .image: true
            default: false
            }
        }
        defer {
            if let history = clipboardHistoryItem?() {
                if files.isEmpty { insert(.separator()) }
                history.preferVisibleImage()
                insert(history)
            }
        }
        guard !files.isEmpty else { return }
        let groups = Dictionary(grouping: files) { $0.groupID ?? $0.id }
        var seen = Set<UUID>()
        let rows = files.compactMap { file -> [ShelfItem]? in
            let key = file.groupID ?? file.id
            return seen.insert(key).inserted ? groups[key] : nil
        }
        insert(.separator())
        insert(.sectionHeader(title: String(localized: "status.recent")))
        for row in rows.prefix(3) { insert(entry(row)) }
        let all = NSMenuItem(title: String(localized: "status.all"), action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: all.title)
        for row in rows { submenu.addItem(entry(row)) }
        submenu.addItem(.separator())
        let clear = NSMenuItem(title: String(localized: "status.clearAll"), action: #selector(clearHistory), keyEquivalent: "")
        clear.image = NSImage(systemSymbolName: "trash", accessibilityDescription: nil)
        clear.preferVisibleImage()
        clear.target = self
        submenu.addItem(clear)
        all.submenu = submenu
        insert(all)
    }

    private func entry(_ files: [ShelfItem]) -> NSMenuItem {
        let item = files[0]
        let grouped = files.count > 1
        let title = grouped ? String(localized: "shelf.stack.fileCount", defaultValue: "\(files.count) files") : item.title
        let row = NSMenuItem(title: title, action: #selector(reveal(_:)), keyEquivalent: "")
        row.target = self
        row.representedObject = files.map(\.id)
        if grouped { row.toolTip = files.prefix(10).map(\.title).joined(separator: "\n") }
        else if case .file(let url) = item.content { row.toolTip = url.path }
        if #available(macOS 14.4, *) {
            row.subtitle = item.addedAt.map(formatter.string(from:)) ?? (grouped ? nil : item.subtitle)
        }
        row.preferVisibleImage()
        setIcon(for: item, on: row, grouped: grouped)
        return row
    }

    private let previews = NSCache<NSUUID, NSImage>()
    private var pending: [UUID: Task<NSImage?, Never>] = [:]

    private func setIcon(for item: ShelfItem, on row: NSMenuItem, grouped: Bool) {
        let key = item.thumbnailID
        if let cached = previews.object(forKey: key as NSUUID) {
            row.image = icon(cached, grouped: grouped)
            return
        }
        guard case .file(let url) = item.content else {
            row.image = icon(item.thumbnail, grouped: grouped)
            return
        }
        let type = UTType(filenameExtension: url.pathExtension) ?? .data
        row.image = icon(NSWorkspace.shared.icon(for: type), grouped: grouped)
        guard type.conforms(to: .image) || type.conforms(to: .pdf) else { return }
        let work = pending[key] ?? Task { @MainActor [weak self] () -> NSImage? in
            defer { self?.pending[key] = nil }
            let access = ScopedFileAccess([url])
            defer { withExtendedLifetime(access) {} }
            guard item.matchesFile(at: url) else { return nil }
            let request = QLThumbnailGenerator.Request(fileAt: url, size: NSSize(width: 48, height: 48),
                                                       scale: 2, representationTypes: .thumbnail)
            guard let result = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request),
                  item.matchesFile(at: url) else { return nil }
            let image = result.nsImage
            self?.previews.countLimit = 128
            self?.previews.setObject(image, forKey: key as NSUUID)
            return image
        }
        pending[key] = work
        Task { [weak row, weak self] in
            guard let image = await work.value, let row, let self else { return }
            row.image = icon(image, grouped: grouped)
        }
    }

    private func icon(_ image: NSImage, grouped: Bool) -> NSImage {
        let size = NSSize(width: 24, height: 24)
        return NSImage(size: size, flipped: false) { bounds in
            var frame = bounds
            if grouped {
                for offset in [4.0, 2.0] {
                    let rect = NSRect(x: offset, y: offset, width: 19, height: 19)
                    let card = NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2)
                    NSColor.white.setFill()
                    card.fill()
                    NSColor.gray.setStroke()
                    card.lineWidth = 0.5
                    card.stroke()
                }
                frame = NSRect(x: 0, y: 0, width: 19, height: 19)
            }
            let scale = min(frame.width / max(image.size.width, 1), frame.height / max(image.size.height, 1))
            let width = image.size.width * scale, height = image.size.height * scale
            image.draw(in: NSRect(x: frame.midX - width / 2, y: frame.midY - height / 2, width: width, height: height))
            return true
        }
    }

    @objc private func reveal(_ sender: NSMenuItem) {
        guard let ids = sender.representedObject as? [UUID] else { return }
        let manager = WindowManager.shared
        manager.shelfViewModel.restoreHistory(Set(ids))
        manager.showShelfWindow()
    }

    @objc private func clearHistory() {
        WindowManager.shared.shelfViewModel.clearFileHistory()
        previews.removeAllObjects()
    }

    @objc private func manageFiles() {
        WindowManager.shared.showPreferencesWindow()
        PreferencesStore.shared.showTemporaryDataFirst = true
        PreferencesStore.shared.showingApplicationData = true
    }
}

@MainActor extension NSMenuItem {
    func preferVisibleImage() {
        if #available(macOS 27, *) {
            #if compiler(>=6.4)
            preferredImageVisibility = .visible
            #else
            // The release builder uses the macOS 26 SDK.
            if responds(to: NSSelectorFromString("setPreferredImageVisibility:")) {
                setValue(1, forKey: "preferredImageVisibility")
            }
            #endif
        }
    }
}
