import Foundation

struct ShelfShortcutSequence {
    enum Action: Equatable {
        case none, toggleShelf, addFromClipboard, waitForSecondPress
    }

    private var firstPressTogglesShelf: Bool?

    mutating func press(togglesShelf: Bool, allowsDoublePress: Bool, openedPointerShelf: Bool) -> Action {
        if openedPointerShelf {
            cancel()
            return .none
        }
        guard allowsDoublePress else { return togglesShelf ? .toggleShelf : .addFromClipboard }
        if firstPressTogglesShelf != nil {
            cancel()
            return .addFromClipboard
        }
        firstPressTogglesShelf = togglesShelf
        return .waitForSecondPress
    }

    mutating func timeout() -> Action {
        let togglesShelf = firstPressTogglesShelf == true
        cancel()
        return togglesShelf ? .toggleShelf : .none
    }

    mutating func cancel() {
        firstPressTogglesShelf = nil
    }
}
