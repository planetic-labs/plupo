import AppKit
import ImageIO

@MainActor
private enum ShelfThumbnail {
    static let cache: NSCache<NSUUID, NSImage> = {
        let cache = NSCache<NSUUID, NSImage>()
        cache.countLimit = 256
        return cache
    }()

    static func image(for content: ShelfItem.Content) -> NSImage {
        switch content {
        case .file(let url):
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            return NSWorkspace.shared.icon(forFile: url.path)
        case .unavailableFile: return symbol("exclamationmark.triangle", description: String(localized: "files.unavailable", defaultValue: "File unavailable"))
        case .text: return symbol("doc.text", description: String(localized: "shelf.content.text", defaultValue: "Text"))
        case .link: return symbol("link", description: String(localized: "shelf.content.link", defaultValue: "Link"))
        case .image(let data, _):
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 256,
                kCGImageSourceCreateThumbnailWithTransform: true
            ]
            if let source = ShelfItem.importableImageSource(data),
               let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                return NSImage(cgImage: image, size: .zero)
            }
            return symbol("photo", description: String(localized: "shelf.content.image", defaultValue: "Image"))
        }
    }

    private static func symbol(_ name: String, description: String) -> NSImage {
        NSImage(systemSymbolName: name, accessibilityDescription: description) ?? NSImage()
    }
}

extension ShelfItem {
    @MainActor var thumbnail: NSImage {
        let key = thumbnailID as NSUUID
        if let existing = ShelfThumbnail.cache.object(forKey: key) { return existing }
        let image = ShelfThumbnail.image(for: content)
        ShelfThumbnail.cache.setObject(image, forKey: key)
        return image
    }
}
