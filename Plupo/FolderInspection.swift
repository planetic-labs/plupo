import Foundation
import ImageIO

nonisolated enum FolderInspection {
    struct Incarnation: Hashable, Sendable {
        let device: Int32
        let inode: UInt64
        let birthSeconds: Int
        let birthNanoseconds: Int

        init(_ file: stat) {
            device = file.st_dev
            inode = file.st_ino
            birthSeconds = file.st_birthtimespec.tv_sec
            birthNanoseconds = file.st_birthtimespec.tv_nsec
        }
    }

    struct FileSnapshot: Equatable, Sendable {
        let incarnation: Incarnation
        let size: off_t
        let modified: timespec

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.incarnation == rhs.incarnation && lhs.size == rhs.size
                && lhs.modified.tv_sec == rhs.modified.tv_sec && lhs.modified.tv_nsec == rhs.modified.tv_nsec
        }
    }

    struct Screenshot: Sendable {
        let data: Data
        let modified: Date
    }

    struct Listing: Sendable {
        var regular: [URL: FileSnapshot] = [:]
        var unreadable: Set<URL> = []

        func rebased(to folder: URL) -> Listing {
            func rebase(_ url: URL) -> URL {
                folder.appendingPathComponent(url.lastPathComponent, isDirectory: false)
            }
            return Listing(regular: Dictionary(uniqueKeysWithValues: regular.map { (rebase($0.key), $0.value) }),
                           unreadable: Set(unreadable.map(rebase)))
        }
    }

    static func files(in folder: URL) throws -> Listing {
        let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                               options: [.skipsHiddenFiles])
        var listing = Listing()
        for url in urls {
            var file = stat()
            if lstat(url.path, &file) != 0 {
                listing.unreadable.insert(url)
            } else if (file.st_mode & S_IFMT) == S_IFREG {
                listing.regular[url] = snapshot(file)
            }
        }
        return listing
    }

    private static func snapshot(_ file: stat) -> FileSnapshot {
        FileSnapshot(incarnation: Incarnation(file), size: file.st_size, modified: file.st_mtimespec)
    }

    enum Candidate: Sendable {
        case excluded, retry, regular(FileSnapshot), screenshot(Screenshot)
    }

    struct Inspection: Sendable {
        let files: Listing
        var candidates: [URL: Candidate] = [:]
    }

    static func inspect(_ listing: Listing, known: [URL: FileSnapshot], pending: Set<URL>,
                        screenshotsOnly: Bool, filter: Set<String>, deferScreenshots: Bool) -> Inspection {
        var inspection = Inspection(files: listing)
        let files = listing.regular
        let candidates = files.keys.filter { url in
            pending.contains(url) || files[url]?.incarnation != known[url]?.incarnation
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        var budget = PlupoTemporaryFiles.maximumBatchBytes
        var screenshotCount = 0
        for url in candidates {
            guard let expected = files[url] else { continue }
            let ext = url.pathExtension.lowercased()
            if !screenshotsOnly && (!filter.isEmpty && !filter.contains(ext)
                || ["download", "crdownload", "part", "partial", "tmp"].contains(ext)) {
                inspection.candidates[url] = .excluded
                continue
            }
            if screenshotsOnly && (screenshotCount >= PlupoTemporaryFiles.maximumImportItems || budget <= 0) { break }
            let result = inspectFile(url, expected: expected, screenshotsOnly: screenshotsOnly,
                                     deferScreenshots: deferScreenshots, limit: budget)
            if case .screenshot(let screenshot) = result {
                screenshotCount += 1
                budget -= screenshot.data.count
            }
            inspection.candidates[url] = result
        }
        return inspection
    }

    private static func inspectFile(_ url: URL, expected: FileSnapshot, screenshotsOnly: Bool,
                                    deferScreenshots: Bool, limit: Int) -> Candidate {
        if !screenshotsOnly && !deferScreenshots { return .regular(expected) }
        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return .retry }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var file = stat()
        guard fstat(descriptor, &file) == 0, (file.st_mode & S_IFMT) == S_IFREG, snapshot(file) == expected else { return .retry }
        let attribute = "com.apple.metadata:kMDItemIsScreenCapture"
        var value = Data(count: 256)
        let count = value.withUnsafeMutableBytes { fgetxattr(descriptor, attribute, $0.baseAddress, $0.count, 0, 0) }
        let isCapture: Bool
        if count > 0 {
            isCapture = (try? PropertyListSerialization.propertyList(from: value.prefix(count), format: nil)) as? Bool == true
        } else if count < 0 && errno != ENOATTR {
            return .retry
        } else {
            isCapture = false
        }
        if !screenshotsOnly { return isCapture ? .excluded : .regular(expected) }
        let bound = min(PlupoTemporaryFiles.maximumImportBytes, limit)
        guard isCapture, file.st_size > 0, file.st_size <= bound,
              let data = try? handle.read(upToCount: bound + 1), data.count == file.st_size,
              fstat(descriptor, &file) == 0, snapshot(file) == expected,
              let source = ShelfItem.importableImageSource(data),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { return .retry }
        let modified = Date(timeIntervalSince1970: Double(expected.modified.tv_sec) + Double(expected.modified.tv_nsec) / 1e9)
        return .screenshot(Screenshot(data: data, modified: modified))
    }
}
