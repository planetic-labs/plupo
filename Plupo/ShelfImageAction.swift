import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

nonisolated enum ShelfImageAction: Sendable {
    enum Format: String, CaseIterable, Sendable {
        case png = "PNG", jpeg = "JPEG", tiff = "TIFF", heic = "HEIC"
        var type: UTType {
            switch self {
            case .png: .png
            case .jpeg: .jpeg
            case .tiff: .tiff
            case .heic: .heic
            }
        }
        var suffix: String { self == .jpeg ? "jpg" : rawValue.lowercased() }
        static var writable: [Self] {
            let identifiers = CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
            return allCases.filter { identifiers.contains($0.type.identifier) }
        }
    }

    case resize(Int), convert(Format), compress(Double), stripMetadata
    case stitch(horizontal: Bool), pdf

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
        init(_ message: String) { self.message = message }
    }

    static func supports(_ item: ShelfItem) -> Bool {
        switch item.content {
        case .image: true
        case .file(let url): item.fileIdentity != nil && UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
        default: false
        }
    }

    func run(_ items: [ShelfItem], context: ActionContext? = nil) throws -> (files: [URL], errors: [String]) {
        guard !items.isEmpty, items.count <= PlupoTemporaryFiles.maximumImportItems else {
            throw Failure(String(localized: "images.selection.limit", defaultValue: "Select between 1 and \(PlupoTemporaryFiles.maximumImportItems) images."))
        }
        switch self {
        case .pdf:
            return ([try makePDF(items, context: context)], [])
        case .stitch(let horizontal):
            return ([try stitch(items, horizontal: horizontal)], [])
        default:
            var files: [URL] = []
            var errors: [String] = []
            var remainingBytes = PlupoTemporaryFiles.maximumBatchBytes
            for (index, item) in items.enumerated() {
                try Task.checkCancellation()
                context?.update(Double(index) / Double(items.count))
                do {
                    let result = try autoreleasepool { try process(item, remainingBytes: remainingBytes) }
                    files.append(result.url)
                    remainingBytes -= result.bytes
                } catch {
                    errors.append("\(item.title): \(error.localizedDescription)")
                }
            }
            return (files, errors)
        }
    }

    private static let maximumPixels = 25_000_000

    private func read(_ item: ShelfItem, maximumSide: Int? = nil) throws -> (CGImage, Format?) {
        let source: CGImageSource?
        switch item.content {
        case .image(let data, _):
            source = ShelfItem.importableImageSource(data)
        case .file(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard item.matchesFile(at: url), let data = PlupoTemporaryFiles.readImportData(url) else {
                throw Failure(String(localized: "images.error.input", defaultValue: "The original is unavailable or exceeds the image input limit."))
            }
            source = ShelfItem.importableImageSource(data)
        default:
            source = nil
        }
        guard let source, CGImageSourceGetCount(source) == 1,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int,
              let height = info[kCGImagePropertyPixelHeight] as? Int else {
            throw Failure(String(localized: "images.error.invalid", defaultValue: "Use a readable, single-frame image within the size limit."))
        }
        let maxSide = min(max(width, height), maximumSide ?? Int.max)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw Failure(String(localized: "images.error.decode", defaultValue: "Could not decode the image."))
        }
        let identifier = CGImageSourceGetType(source) as String?
        return (image, Format.writable.first { $0.type.identifier == identifier })
    }

    private func process(_ item: ShelfItem, remainingBytes: Int) throws -> (url: URL, bytes: Int) {
        guard remainingBytes > 0 else { throw Failure(String(localized: "images.error.batchSize", defaultValue: "The output batch size limit was reached.")) }
        let maxSide: Int?
        if case .resize(let side) = self { maxSide = side } else { maxSide = nil }
        let (image, originalFormat) = try read(item, maximumSide: maxSide)
        let format: Format
        let label: String
        let quality: Double?
        switch self {
        case .resize: (format, label, quality) = (originalFormat ?? .png, "Resized", nil)
        case .convert(let target): (format, label, quality) = (target, "Converted", nil)
        case .compress(let value): (format, label, quality) = (.jpeg, "Compressed", value)
        case .stripMetadata: (format, label, quality) = (.png, "Metadata Removed", nil)
        default: throw Failure(String(localized: "images.error.operation", defaultValue: "Invalid image operation."))
        }
        let name = (item.title as NSString).deletingPathExtension
        let data = try encode(image, format: format, quality: quality)
        return (try save(data, name: "\(String(name.prefix(50))) - \(label).\(format.suffix)",
                         limit: remainingBytes), data.count)
    }

    private func encode(_ image: CGImage, format: Format, quality: Double? = nil) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, format.type.identifier as CFString, 1, nil) else {
            throw Failure(String(localized: "images.error.format", defaultValue: "The selected format is unavailable."))
        }
        var options: [CFString: Any] = [:]
        if let quality { options[kCGImageDestinationLossyCompressionQuality] = quality }
        if format == .jpeg { options[kCGImageDestinationBackgroundColor] = CGColor(gray: 1, alpha: 1) }
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Failure(String(localized: "images.error.encode", defaultValue: "Could not encode the image.")) }
        return data as Data
    }

    private func stitch(_ items: [ShelfItem], horizontal: Bool) throws -> URL {
        var images: [CGImage] = []
        var width = 0
        var height = 0
        for item in items {
            let image = try autoreleasepool { try read(item).0 }
            width = horizontal ? width + image.width : max(width, image.width)
            height = horizontal ? max(height, image.height) : height + image.height
            guard width <= Self.maximumPixels / height else { throw Failure(String(localized: "images.error.combinedSize", defaultValue: "The combined image is too large.")) }
            images.append(image)
        }
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let canvas = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                     bytesPerRow: 0, space: colorSpace,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw Failure(String(localized: "images.error.allocate", defaultValue: "Could not allocate the combined image."))
        }
        var x = 0
        var y = height
        for image in images {
            try Task.checkCancellation()
            if !horizontal { y -= image.height }
            canvas.draw(image, in: CGRect(x: x, y: horizontal ? height - image.height : y,
                                          width: image.width, height: image.height))
            if horizontal { x += image.width }
        }
        guard let stitched = canvas.makeImage() else { throw Failure(String(localized: "images.error.combine", defaultValue: "Could not combine the images.")) }
        return try save(encode(stitched, format: .png), name: "Combined Images.png")
    }

    private func makePDF(_ items: [ShelfItem], context: ActionContext?) throws -> URL {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data), let pdf = CGContext(consumer: consumer, mediaBox: nil, nil) else {
            throw Failure(String(localized: "images.error.pdf", defaultValue: "Could not create the PDF."))
        }
        for (index, item) in items.enumerated() {
            try Task.checkCancellation()
            context?.update(Double(index) / Double(items.count))
            try autoreleasepool {
                let (image, _) = try read(item, maximumSide: 2400)
                let scale = min(1, 1200 / Double(max(image.width, image.height)))
                var page = CGRect(x: 0, y: 0, width: Double(image.width) * scale, height: Double(image.height) * scale)
                let bounds = Data(bytes: &page, count: MemoryLayout<CGRect>.size)
                pdf.beginPDFPage([kCGPDFContextMediaBox: bounds] as CFDictionary)
                pdf.draw(image, in: page)
                pdf.endPDFPage()
            }
            guard data.length <= PlupoTemporaryFiles.maximumBatchBytes else { throw Failure(String(localized: "images.error.pdfSize", defaultValue: "The PDF is too large.")) }
        }
        pdf.closePDF()
        return try save(data as Data, name: "Images.pdf")
    }

    private func save(_ data: Data, name: String, limit: Int = PlupoTemporaryFiles.maximumBatchBytes) throws -> URL {
        guard data.count <= limit else { throw Failure(String(localized: "images.error.outputSize", defaultValue: "The output exceeds the size limit.")) }
        guard let url = PlupoTemporaryFiles.writeExport(data, itemID: UUID(), fileName: name, kind: .imported) else {
            throw Failure(String(localized: "images.error.save", defaultValue: "Could not save the result."))
        }
        return url
    }
}
