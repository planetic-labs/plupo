import AppKit
import Quartz

final class PreviewController: NSObject, NSWindowDelegate {
    static let shared = PreviewController()
    private var window: NSWindow?
    private var preview: QLPreviewView?
    private var linkURL: URL?
    private var fileAccess: ScopedFileAccess?

    func show(_ item: ShelfItem) {
        if window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.delegate = self
            self.window = window
        }
        guard let window else { return }
        preview?.close()
        preview = nil
        linkURL = nil
        fileAccess = nil
        window.title = item.title
        switch item.content {
        case .link(let url, _):
            let label = NSTextField(wrappingLabelWithString: url.absoluteString)
            label.isSelectable = true
            let button = NSButton(title: ShelfItem.isWebLink(url) ? String(localized: "links.open", defaultValue: "Open Link") : String(localized: "links.openExternal", defaultValue: "Open Link…"),
                                  target: self, action: #selector(openLink))
            let copy = NSButton(title: String(localized: "links.copyAddress", defaultValue: "Copy Address"), target: self, action: #selector(copyLink))
            linkURL = url
            let stack = NSStackView(views: [label, button, copy])
            stack.orientation = .vertical
            stack.spacing = 20
            let container = NSView()
            stack.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 24),
                stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -24),
                stack.centerYAnchor.constraint(equalTo: container.centerYAnchor)
            ])
            window.contentView = container
        default:
            guard let url = item.exportURL,
                  let view = QLPreviewView(frame: NSRect(x: 0, y: 0, width: 640, height: 480), style: .normal) else {
                let alert = NSAlert()
                alert.messageText = String(localized: "preview.error.title", defaultValue: "Could not preview this item")
                alert.informativeText = String(localized: "preview.error.unavailable", defaultValue: "The file may no longer be available.")
                alert.runModal()
                return
            }
            view.previewItem = url as NSURL
            fileAccess = ScopedFileAccess([url])
            view.autostarts = false
            view.shouldCloseWithWindow = false
            window.contentView = view
            preview = view
        }
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func openLink(_ sender: NSButton) {
        guard let url = linkURL else { return }
        let workspace = NSWorkspace.shared
        if ShelfItem.isWebLink(url) {
            workspace.open(url)
            return
        }
        let handler = url.isFileURL ? nil : workspace.urlForApplication(toOpen: url)
        let alert = NSAlert()
        if let handler {
            let appName = FileManager.default.displayName(atPath: handler.path)
            alert.messageText = String(localized: "links.openConfirm", defaultValue: "Open this address in \(appName)?")
            alert.informativeText = url.absoluteString
            alert.addButton(withTitle: String(localized: "common.cancel", defaultValue: "Cancel"))
            alert.addButton(withTitle: String(localized: "links.copyAddress", defaultValue: "Copy Address"))
            alert.addButton(withTitle: String(localized: "common.open", defaultValue: "Open"))
            switch alert.runModal() {
            case .alertSecondButtonReturn: copyLink()
            case .alertThirdButtonReturn:
                workspace.open([url], withApplicationAt: handler, configuration: .init(), completionHandler: nil)
            default: break
            }
        } else {
            alert.messageText = String(localized: "links.noHandler", defaultValue: "No application can open this address")
            alert.informativeText = url.absoluteString
            alert.addButton(withTitle: String(localized: "common.close", defaultValue: "Close"))
            alert.addButton(withTitle: String(localized: "links.copyAddress", defaultValue: "Copy Address"))
            if alert.runModal() == .alertSecondButtonReturn { copyLink() }
        }
    }

    @objc private func copyLink() {
        guard let linkURL else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(linkURL.absoluteString, forType: .string)
    }

    func windowWillClose(_ notification: Notification) {
        preview?.close()
        preview = nil
        fileAccess = nil
        window?.contentView = nil
    }
}
