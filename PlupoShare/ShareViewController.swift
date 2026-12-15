import AppKit
import OSLog
import UniformTypeIdentifiers

final class ShareViewController: NSViewController {
    private let logger = Logger(subsystem: "org.plupo.Plupo", category: "Share")
    private var request: Task<Void, Never>?
    private var deadline: Task<Void, Never>?
    private var finished = false
    private var providers: [NSItemProvider] = []
    private var files: [URL?] = []
    private var next = 0
    private var received = 0

    override func loadView() {
        let frame = NSRect(x: 0, y: 0, width: 300, height: 72)
        let content = NSView(frame: frame)
        let label = NSTextField(labelWithString: String(localized: "share.progress", defaultValue: "Adding files to Plupo…"))
        label.frame = frame.insetBy(dx: 20, dy: 20)
        label.alignment = .center
        label.autoresizingMask = [.width, .height]
        content.addSubview(label)
        view = content
        preferredContentSize = frame.size
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        guard deadline == nil, request == nil, !finished, let context = extensionContext else { return }
        providers = context.inputItems.compactMap { $0 as? NSExtensionItem }.flatMap { $0.attachments ?? [] }
        guard !providers.isEmpty else { finish(error: CocoaError(.fileReadUnsupportedScheme)); return }
        files = [URL?](repeating: nil, count: providers.count)
        deadline = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(10)) }
            catch { return }
            self?.finish(error: URLError(.timedOut))
        }
        for _ in 0..<min(3, providers.count) { readNext() }
    }

    private func readNext() {
        guard !finished, next < providers.count else { return }
        let index = next
        next += 1
        providers[index].loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { [weak self] item, error in
            let url = error == nil ? Self.fileURL(from: item) : nil
            DispatchQueue.main.async { [weak self] in self?.receive(url, at: index) }
        }
    }

    private func receive(_ url: URL?, at index: Int) {
        guard !finished, files.indices.contains(index), files[index] == nil else { return }
        guard let url else { finish(error: CocoaError(.fileReadUnsupportedScheme)); return }
        files[index] = url
        received += 1
        guard received == providers.count else { readNext(); return }
        let selection = files.compactMap { $0 }
        // Launch Services owns the operation once the request is submitted.
        deadline?.cancel()
        deadline = nil
        providers.removeAll()
        files.removeAll()
        request = Task { [weak self] in
            guard let self else { return }
            let app = Bundle(for: Self.self).bundleURL
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            let access = selection.filter { $0.startAccessingSecurityScopedResource() }
            defer { access.forEach { $0.stopAccessingSecurityScopedResource() } }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            do {
                _ = try await NSWorkspace.shared.open(selection, withApplicationAt: app, configuration: configuration)
                finish()
            } catch {
                finish(error: error)
            }
        }
    }

    private func finish(error: Error? = nil) {
        guard !finished else { return }
        finished = true
        deadline?.cancel()
        request?.cancel()
        providers.removeAll()
        files.removeAll()
        if let error {
            logger.error("Share request failed: \((error as NSError).domain, privacy: .public) \((error as NSError).code)")
            extensionContext?.cancelRequest(withError: error)
        } else {
            extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
        }
    }

    nonisolated private static func fileURL(from value: NSSecureCoding?) -> URL? {
        if let url = value as? URL, isLocalFileURL(url) { return url }
        if let data = value as? Data,
           let url = URL(dataRepresentation: data, relativeTo: nil), isLocalFileURL(url) { return url }
        return nil
    }

    nonisolated private static func isLocalFileURL(_ url: URL) -> Bool {
        guard url.isFileURL, let parts = URLComponents(url: url, resolvingAgainstBaseURL: true),
              parts.user == nil, parts.password == nil, parts.port == nil,
              parts.path.hasPrefix("/"), !parts.path.hasPrefix("//") else { return false }
        let host = parts.host?.lowercased() ?? ""
        return host.isEmpty || host == "localhost"
    }
}
