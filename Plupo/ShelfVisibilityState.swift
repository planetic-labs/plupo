import CoreGraphics
import Foundation

struct ShelfVisibilityState {
    enum DragSource: Hashable {
        case monitor, shelf
    }

    enum PointerPresentation {
        case hidden, dragging, holdingFn
    }

    private(set) var mode: ShowBehavior = .dragStarts
    var desiredVisible = false
    var dragSources: Set<DragSource> = []
    private(set) var sideRequestedByFn = false
    private(set) var pointerRequestedByFn = false
    var pointerPresentation: PointerPresentation = .hidden

    enum PointerChange {
        case none, show, dismiss
    }

    var showsSideShelf: Bool { desiredVisible || sideRequestedByFn }

    var shouldAutoHide: Bool {
        pointerPresentation != .holdingFn &&
            (canAutoHide || (pointerPresentation == .dragging && dragSources.isEmpty && !isLoadingDrop))
    }

    mutating func setFnRequests(side: Bool, pointer: Bool) -> PointerChange {
        let pointerChanged = pointerRequestedByFn != pointer
        sideRequestedByFn = side
        pointerRequestedByFn = pointer
        guard pointerChanged else { return .none }
        if pointer { return .show }
        return pointerPresentation == .holdingFn ? .dismiss : .none
    }

    var itemCount = 0
    var isLoadingDrop = false
    var hasDropError = false

    var canAutoHide: Bool {
        mode == .dragStarts && dragSources.isEmpty && itemCount == 0 && !isLoadingDrop && !hasDropError
    }

    mutating func apply(mode: ShowBehavior) {
        self.mode = mode
        switch mode {
        case .always: desiredVisible = true
        case .shortcut: desiredVisible = false
        case .dragStarts: desiredVisible = itemCount > 0 || !dragSources.isEmpty || isLoadingDrop || hasDropError
        }
    }
}

enum ShelfGeometry {
    static func pointerFrame(in area: CGRect, pointer: CGPoint, size: CGFloat,
                             horizontalOffset: CGFloat, downwardOffset: CGFloat) -> CGRect {
        let x = pointer.x + horizontalOffset - size / 2
        let y = pointer.y - downwardOffset - size / 2
        return CGRect(x: max(area.minX, min(x, area.maxX - size)),
                      y: max(area.minY, min(y, area.maxY - size)),
                      width: size, height: size)
    }

    static func sideFrame(in area: CGRect, position: ShelfPosition, size: CGSize, offset: CGFloat?,
                          legacyAlignment: ShelfAlignment, visible: Bool, collapsed: Bool) -> CGRect {
        let isLeft = position == .left
        let y: CGFloat
        if let offset {
            y = max(area.minY, min(area.midY - size.height / 2 + offset, area.maxY - size.height))
        } else {
            switch legacyAlignment {
            case .top: y = area.maxY - size.height - 20
            case .center: y = area.midY - size.height / 2
            case .bottom: y = area.minY + 20
            }
        }

        if collapsed {
            let handle = CGSize(width: 22, height: 74)
            let x = isLeft ? area.minX : area.maxX - handle.width
            let origin = max(area.minY, min(y + (size.height - handle.height) / 2, area.maxY - handle.height))
            return CGRect(origin: CGPoint(x: x, y: origin), size: handle)
        }

        let x: CGFloat
        if visible {
            x = isLeft ? area.minX + 8 : area.maxX - size.width - 8
        } else {
            x = isLeft ? area.minX - size.width - 20 : area.maxX + 20
        }
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }
}
