import AppKit

final class StatusItemDropView: NSView {
    private weak var button: NSStatusBarButton?
    private let onDrop: ([NSItemProvider], Int) -> Bool

    init(button: NSStatusBarButton, onDrop: @escaping ([NSItemProvider], Int) -> Bool) {
        self.button = button
        self.onDrop = onDrop
        super.init(frame: button.bounds)
        autoresizingMask = [.width, .height]
        registerForDraggedTypes(ShelfImportPolicy.pasteboardTypes)
    }

    required init?(coder: NSCoder) { nil }

    override func mouseDown(with event: NSEvent) {
        button?.mouseDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        button?.rightMouseDown(with: event)
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard sender.canImportToShelf else { return [] }
        button?.highlight(true)
        return .copy
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        button?.highlight(false)
    }

    override func draggingEnded(_ sender: any NSDraggingInfo) {
        button?.highlight(false)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        defer { button?.highlight(false) }
        guard sender.canImportToShelf else { return false }
        let pasteboard = sender.draggingPasteboard
        return onDrop(ShelfImportPolicy.providers(from: pasteboard), pasteboard.pasteboardItems?.count ?? 0)
    }

}

extension NSDraggingInfo {
    var canImportToShelf: Bool {
        !(draggingSource is NativeDragSource.DragView)
            && draggingSourceOperationMask.contains(.copy)
            && draggingPasteboard.availableType(from: ShelfImportPolicy.pasteboardTypes) != nil
    }
}
