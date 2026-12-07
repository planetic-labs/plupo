import Foundation

// One periodic directory listing per physical folder. Each subscriber applies
// its own import policy to the listing and owns its own security scope.
final class FolderPollingSource {
    struct Key: Hashable {
        private let path: URL?
        private let volume: String?
        private let inode: UInt64?

        init(path: URL, identity: ShelfItem.FileIdentity?) {
            if let identity {
                self.path = nil
                volume = identity.volumeUUID ?? String(identity.device)
                inode = identity.inode
            } else {
                self.path = path
                volume = nil
                inode = nil
            }
        }
    }

    private struct Subscriber {
        let folder: URL
        let receive: (Result<FolderInspection.Listing, Error>, URL) -> Void
    }

    private static var sources: [Key: FolderPollingSource] = [:]
    private let key: Key
    private let queue = DispatchQueue(label: "org.plupo.folder-listing", qos: .utility)
    private var subscribers: [UUID: Subscriber] = [:]
    private var timer: Timer?
    private var isReading = false

    private init(key: Key) {
        self.key = key
    }

    static func subscribe(to key: Key, folder: URL, receive: @escaping (Result<FolderInspection.Listing, Error>, URL) -> Void) -> () -> Void {
        let source = sources[key] ?? FolderPollingSource(key: key)
        sources[key] = source
        let id = UUID()
        source.subscribers[id] = Subscriber(folder: folder, receive: receive)
        source.start()
        return { [weak source] in
            source?.subscribers.removeValue(forKey: id)
            source?.removeIfIdle()
        }
    }

    private func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        guard !isReading, let folder = subscribers.values.first?.folder else { return }
        let recipients = Set(subscribers.keys)
        isReading = true
        queue.async { [weak self] in
            let accessing = folder.startAccessingSecurityScopedResource()
            let result = Result { try FolderInspection.files(in: folder) }
            if accessing { folder.stopAccessingSecurityScopedResource() }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isReading = false
                for id in recipients {
                    self.subscribers[id]?.receive(result, folder)
                }
                self.removeIfIdle()
            }
        }
    }

    private func removeIfIdle() {
        guard subscribers.isEmpty else { return }
        timer?.invalidate()
        timer = nil
        if !isReading, Self.sources[key] === self { Self.sources.removeValue(forKey: key) }
    }
}
