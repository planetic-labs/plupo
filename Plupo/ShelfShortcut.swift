import AppKit
import Carbon
import Combine
import CoreGraphics
import Foundation

struct RecordedShortcut: Codable, Equatable {
    let key: UInt32
    let modifiers: UInt32
    let character: String
    var title: String {
        var label = ""
        for (bit, symbol) in [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
            where modifiers & UInt32(bit) != 0 { label += symbol }
        if let value = character.unicodeScalars.first?.value, (0xF704...0xF726).contains(value) {
            return label + "F\(value - 0xF703)"
        }
        return label + (character == " " ? String(localized: "shortcuts.key.space", defaultValue: "Space") : character.uppercased())
    }

    var appKitModifiers: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers & UInt32(cmdKey) != 0 { flags.insert(.command) }
        if modifiers & UInt32(controlKey) != 0 { flags.insert(.control) }
        if modifiers & UInt32(optionKey) != 0 { flags.insert(.option) }
        if modifiers & UInt32(shiftKey) != 0 { flags.insert(.shift) }
        return flags
    }

    static func record() -> Self? {
        let dialog = NSAlert()
        dialog.messageText = String(localized: "shortcuts.record.title", defaultValue: "Press a keyboard shortcut")
        dialog.informativeText = String(localized: "shortcuts.record.help", defaultValue: "Press a key with Command or Control, or press a function key. Escape cancels.")
        dialog.addButton(withTitle: String(localized: "common.cancel", defaultValue: "Cancel"))
        var result: Self?
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { () -> Void in
                if event.keyCode == kVK_Escape {
                    NSApp.abortModal()
                    return
                }
                let flags = event.modifierFlags
                let functionNumber = event.specialKey.flatMap {
                    (0xF704...0xF726).contains($0.rawValue) ? $0.rawValue - 0xF703 : nil
                }
                guard flags.contains(.command) || flags.contains(.control) || functionNumber != nil else {
                    NSSound.beep()
                    return
                }
                var mask: Int = 0
                for (flag, bit): (NSEvent.ModifierFlags, Int) in [
                    (.control, controlKey), (.option, optionKey), (.shift, shiftKey), (.command, cmdKey)
                ] where flags.contains(flag) {
                    mask |= bit
                }
                guard let character = event.charactersIgnoringModifiers, !character.isEmpty else { return }
                result = Self(key: UInt32(event.keyCode), modifiers: UInt32(mask), character: character)
                NSApp.abortModal()
            }
            return nil
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }
        dialog.runModal()
        return result
    }
}

enum ShelfShortcutChoice: String, CaseIterable, Identifiable {
    case disabled = "Off"
    case custom = "Custom"
    case yoink = "F5"
    case commandShiftY = "⌘⇧Y"
    case controlOptionY = "⌃⌥Y"
    case controlOptionSpace = "⌃⌥Space"
    case commandOptionJ = "⌘⌥J"

    var id: Self { self }

    var displayTitle: String {
        switch self {
        case .disabled: String(localized: "common.off", defaultValue: "Off")
        case .custom: String(localized: "shortcuts.custom", defaultValue: "Custom")
        case .controlOptionSpace: String(localized: "shortcuts.key.controlOptionSpace", defaultValue: "⌃⌥Space")
        default: rawValue
        }
    }

    var binding: (key: UInt32, modifiers: UInt32)? {
        switch self {
        case .disabled, .custom: return nil
        case .yoink: return (UInt32(kVK_F5), 0)
        case .commandShiftY: return (UInt32(kVK_ANSI_Y), UInt32(cmdKey | shiftKey))
        case .controlOptionY: return (UInt32(kVK_ANSI_Y), UInt32(controlKey | optionKey))
        case .controlOptionSpace: return (UInt32(kVK_Space), UInt32(controlKey | optionKey))
        case .commandOptionJ: return (UInt32(kVK_ANSI_J), UInt32(cmdKey | optionKey))
        }
    }
}

enum ClipboardShortcutChoice: String, CaseIterable, Identifiable {
    case doubleF5 = "F5 twice (Yoink)"
    case dropover = "⌥⇧A (Dropover)"
    case controlOptionA = "⌃⌥A"
    case disabled = "Off"
    case custom = "Custom"

    var id: Self { self }

    var title: String {
        switch self {
        case .doubleF5: String(localized: "shortcuts.doubleF5", defaultValue: "F5 twice")
        case .disabled: String(localized: "common.off", defaultValue: "Off")
        case .custom: String(localized: "shortcuts.custom", defaultValue: "Custom")
        default: rawValue
        }
    }

    var binding: (key: UInt32, modifiers: UInt32)? {
        switch self {
        case .doubleF5: return ShelfShortcutChoice.yoink.binding
        case .dropover: return (UInt32(kVK_ANSI_A), UInt32(optionKey | shiftKey))
        case .controlOptionA: return (UInt32(kVK_ANSI_A), UInt32(controlKey | optionKey))
        case .disabled, .custom: return nil
        }
    }
}

enum MenuShortcutAction: String, CaseIterable, Identifiable {
    case toggleShelf = "Toggle Shelf"
    case preferences = "Open Preferences"
    case quit = "Quit Plupo"

    var id: Self { self }

    var localizedTitle: String {
        switch self {
        case .toggleShelf: String(localized: "shelf.toggle", defaultValue: "Toggle Shelf")
        case .preferences: String(localized: "settings.open", defaultValue: "Open Preferences")
        case .quit: String(localized: "quit.action", defaultValue: "Quit Plupo")
        }
    }

    var alternateKey: String { rawValue + ".alternate" }

    var defaultKey: String {
        switch self {
        case .toggleShelf: return "y"
        case .preferences: return ","
        case .quit: return "q"
        }
    }
}

final class ShelfShortcut: ObservableObject {
    private enum Key {
        static let alternateShortcuts = "alternateShortcuts"
        static let clipboardGlobalShortcut = "clipboardGlobalShortcut"
        static let customClipboardShortcut = "customClipboardShortcut"
        static let customShelfShortcut = "customShelfShortcut"
        static let restoreShortcut = "restoreLastRemovedShortcut"
        static let restoreShortcutDisabled = "restoreLastRemovedShortcutDisabled"
        static let disabledMenuShortcuts = "disabledMenuShortcuts"
        static let localMenuShortcuts = "localMenuShortcuts"
        static let pointerShelfShortcut = "pointerShelfShortcut"
        static let pointerShelfShortcutDisabled = "pointerShelfShortcutDisabled"
        static let shelfGlobalShortcut = "shelfGlobalShortcut"
        static let showPointerShelfWhileHoldingFn = "showPointerShelfWhileHoldingFn"
        static let showShelfWhileHoldingFn = "showShelfWhileHoldingFn"
    }

    static let shared = ShelfShortcut()

    @Published private(set) var choice: ShelfShortcutChoice
    @Published private(set) var errorMessage: String?

    @Published private(set) var clipboardChoice: ClipboardShortcutChoice
    @Published private(set) var clipboardError: String?

    @Published private(set) var customShelf = ShelfShortcut.loadRecorded(Key.customShelfShortcut)
    @Published private(set) var customClipboard = ShelfShortcut.loadRecorded(Key.customClipboardShortcut)

    private static func loadRecorded(_ key: String) -> RecordedShortcut? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(RecordedShortcut.self, from: data)
    }

    func recordCustom(clipboard: Bool) {
        guard let shortcut = RecordedShortcut.record() else { return }
        if clipboard {
            let previous = customClipboard
            customClipboard = shortcut
            applyClipboard(.custom, rollback: { customClipboard = previous })
            if clipboardError == nil {
                UserDefaults.standard.set(try? JSONEncoder().encode(shortcut), forKey: Key.customClipboardShortcut)
            }
        } else {
            let previous = customShelf
            if choice == .custom, previous == shortcut, hotKeys.contains(.shelf) { return }
            customShelf = shortcut
            apply(.custom, rebind: true)
            if errorMessage == nil {
                UserDefaults.standard.set(try? JSONEncoder().encode(shortcut), forKey: Key.customShelfShortcut)
            } else {
                customShelf = previous
            }
        }
    }

    @Published var menuShortcuts: [String: RecordedShortcut] = {
        guard let data = UserDefaults.standard.data(forKey: Key.localMenuShortcuts) else { return [:] }
        return (try? JSONDecoder().decode([String: RecordedShortcut].self, from: data)) ?? [:]
    }() {
        didSet {
            UserDefaults.standard.set(try? JSONEncoder().encode(menuShortcuts), forKey: Key.localMenuShortcuts)
        }
    }

    @Published var disabledMenuShortcuts = Set(UserDefaults.standard.stringArray(forKey: Key.disabledMenuShortcuts) ?? []) {
        didSet { UserDefaults.standard.set(Array(disabledMenuShortcuts), forKey: Key.disabledMenuShortcuts) }
    }

    @Published private(set) var menuShortcutError: String?

    func recordMenuShortcut(_ action: MenuShortcutAction, alternate: Bool = false) {
        guard let shortcut = RecordedShortcut.record() else { return }
        let key = alternate ? action.alternateKey : action.rawValue
        let occupied = MenuShortcutAction.allCases.flatMap { other in
            var bindings: [(String, String, NSEvent.ModifierFlags)] = []
            if !disabledMenuShortcuts.contains(other.rawValue) {
                let primary = menuShortcuts[other.rawValue]
                bindings.append((other.rawValue, primary?.character ?? other.defaultKey, primary?.appKitModifiers ?? .command))
            }
            if let secondary = menuShortcuts[other.alternateKey] {
                bindings.append((other.alternateKey, secondary.character, secondary.appKitModifiers))
            }
            return bindings
        }
        guard !occupied.contains(where: {
            $0.0 != key && $0.1.lowercased() == shortcut.character.lowercased() && $0.2 == shortcut.appKitModifiers
        }) else {
            menuShortcutError = String(localized: "shortcuts.menu.conflict", defaultValue: "This shortcut is already assigned to a menu command.")
            return
        }
        menuShortcutError = nil
        menuShortcuts[key] = shortcut
        if !alternate { disabledMenuShortcuts.remove(action.rawValue) }
    }

    func restoreMenuDefaults() {
        menuShortcuts.removeAll()
        disabledMenuShortcuts.removeAll()
        menuShortcutError = nil
    }

    @Published private(set) var pointerShortcut = ShelfShortcut.loadRecorded(Key.pointerShelfShortcut)
    @Published private(set) var pointerShortcutDisabled =
        UserDefaults.standard.object(forKey: Key.pointerShelfShortcutDisabled) as? Bool ?? true
    @Published private(set) var pointerShortcutError: String?
    nonisolated enum HotKeyAction: UInt32 {
        case shelf = 1, clipboard, pointer, alternateShelf, alternateClipboard, alternatePointer, defaultPointer, restore, defaultRestore

        static let alternates: [Self] = [.alternateShelf, .alternateClipboard, .alternatePointer]
    }

    private lazy var hotKeys = CarbonHotKeyRegistry { [weak self] action, duration in
        self?.handleHotKey(action, duration: duration)
    }

    @Published private var restoreShortcut = ShelfShortcut.loadRecorded(Key.restoreShortcut)
    @Published private(set) var restoreDisabled = UserDefaults.standard.bool(forKey: Key.restoreShortcutDisabled)
    @Published private(set) var restoreShortcutError: String?
    private let f5Binding = (key: UInt32(kVK_F5), modifiers: UInt32(0))

    var restoreShortcutTitle: String {
        if restoreDisabled { return String(localized: "common.off", defaultValue: "Off") }
        return restoreShortcut?.title ?? String(localized: "shortcuts.holdF5", defaultValue: "Hold F5")
    }

    func recordRestoreShortcut() {
        guard let shortcut = RecordedShortcut.record() else { return }
        if (shortcut.key, shortcut.modifiers) == f5Binding {
            setRestoreShortcut(nil, disabled: false)
        } else if hotKeys.register((shortcut.key, shortcut.modifiers), for: .restore) {
            setRestoreShortcut(shortcut, disabled: false)
        } else {
            restoreShortcutError = String(localized: "shortcuts.conflict", defaultValue: "This shortcut is unavailable. Choose a different one.")
        }
    }

    func setRestoreShortcut(_ shortcut: RecordedShortcut? = nil, disabled: Bool) {
        if shortcut == nil { hotKeys.unregister(.restore) }
        restoreShortcut = shortcut
        restoreDisabled = disabled
        UserDefaults.standard.set(try? JSONEncoder().encode(shortcut), forKey: Key.restoreShortcut)
        UserDefaults.standard.set(disabled, forKey: Key.restoreShortcutDisabled)
        refreshDefaultBindings()
    }

    private func refreshDefaultBindings() {
        hotKeys.unregister(.defaultRestore)
        refreshDefaultPointerRegistration()
        if let restoreShortcut, !restoreDisabled {
            restoreShortcutError = hotKeys.register((restoreShortcut.key, restoreShortcut.modifiers), for: .restore)
                ? nil : String(localized: "shortcuts.restore.unavailable", defaultValue: "The restore shortcut is unavailable. Choose a different one.")
            return
        }
        restoreShortcutError = nil
        guard !restoreDisabled else { return }
        let sharesF5 = [HotKeyAction.shelf, .clipboard, .defaultPointer, .alternateShelf, .alternateClipboard, .alternatePointer]
            .contains { hotKeys.binding(for: $0).map { $0 == f5Binding } == true }
        if !sharesF5 && !hotKeys.register(f5Binding, for: .defaultRestore) {
            restoreShortcutError = String(localized: "shortcuts.restore.fiveUnavailable", defaultValue: "F5 is unavailable. Choose a different restore shortcut.")
        }
    }

    var pointerShortcutTitle: String {
        pointerShortcut?.title ?? (pointerShortcutDisabled ? String(localized: "common.off", defaultValue: "Off") : "F5")
    }

    func recordPointerShortcut() {
        guard let shortcut = RecordedShortcut.record() else { return }
        if shortcut.key == UInt32(kVK_F5), shortcut.modifiers == 0 {
            restorePointerShortcut()
            return
        }
        if registerPointerShortcut(shortcut) {
            pointerShortcut = shortcut
            pointerShortcutDisabled = false
            UserDefaults.standard.removeObject(forKey: Key.pointerShelfShortcutDisabled)
            UserDefaults.standard.set(try? JSONEncoder().encode(shortcut), forKey: Key.pointerShelfShortcut)
            refreshDefaultBindings()
        }
    }

    func clearPointerShortcut() {
        hotKeys.unregister(.pointer)
        pointerShortcut = nil
        pointerShortcutDisabled = true
        pointerShortcutError = nil
        UserDefaults.standard.removeObject(forKey: Key.pointerShelfShortcut)
        UserDefaults.standard.set(true, forKey: Key.pointerShelfShortcutDisabled)
        refreshDefaultBindings()
    }

    func restorePointerShortcut() {
        clearPointerShortcut()
        pointerShortcutDisabled = false
        UserDefaults.standard.set(false, forKey: Key.pointerShelfShortcutDisabled)
        refreshDefaultBindings()
    }

    private func releaseDefaultPointerRegistration() {
        hotKeys.unregister(.defaultRestore)
        hotKeys.unregister(.defaultPointer)
    }

    private func refreshDefaultPointerRegistration() {
        releaseDefaultPointerRegistration()
        guard pointerShortcut == nil, !pointerShortcutDisabled else { return }
        pointerShortcutError = nil
        guard !(choice == .yoink && hotKeys.contains(.shelf)),
              !(clipboardChoice == .doubleF5 && hotKeys.contains(.clipboard)) else { return }
        guard hotKeys.register((UInt32(kVK_F5), 0), for: .defaultPointer) else {
            pointerShortcutError = String(localized: "shortcuts.toggle.fiveUnavailable", defaultValue: "F5 is unavailable. Choose another shortcut.")
            return
        }
    }

    @discardableResult
    private func registerPointerShortcut(_ shortcut: RecordedShortcut) -> Bool {
        pointerShortcutError = nil
        guard hotKeys.register((shortcut.key, shortcut.modifiers), for: .pointer) else {
            pointerShortcutError = String(localized: "shortcuts.conflict", defaultValue: "This shortcut is unavailable. Choose a different one.")
            return false
        }
        return true
    }

    @Published private(set) var alternateShortcuts: [UInt32: RecordedShortcut] = {
        guard let data = UserDefaults.standard.data(forKey: Key.alternateShortcuts) else { return [:] }
        return (try? JSONDecoder().decode([UInt32: RecordedShortcut].self, from: data)) ?? [:]
    }()
    @Published private(set) var alternateShortcutError: String?

    func recordAlternate(_ id: UInt32) {
        guard let shortcut = RecordedShortcut.record() else { return }
        hotKeys.unregister(.defaultRestore)
        defer { refreshDefaultBindings() }
        guard registerAlternate(shortcut, id: id) else { return }
        alternateShortcuts[id] = shortcut
        saveAlternates()
    }

    func clearAlternate(_ id: UInt32) {
        if let action = HotKeyAction(rawValue: id), HotKeyAction.alternates.contains(action) { hotKeys.unregister(action) }
        alternateShortcuts.removeValue(forKey: id)
        alternateShortcutError = nil
        saveAlternates()
        refreshDefaultBindings()
    }

    private func saveAlternates() {
        UserDefaults.standard.set(try? JSONEncoder().encode(alternateShortcuts), forKey: Key.alternateShortcuts)
    }

    @discardableResult
    private func registerAlternate(_ shortcut: RecordedShortcut, id: UInt32) -> Bool {
        guard let action = HotKeyAction(rawValue: id), HotKeyAction.alternates.contains(action),
              hotKeys.register((shortcut.key, shortcut.modifiers), for: action) else {
            alternateShortcutError = String(localized: "shortcuts.unavailable", defaultValue: "Shortcut unavailable: \(shortcut.title).")
            return false
        }
        alternateShortcutError = nil
        return true
    }

    private let clipboardPreferenceKey = Key.clipboardGlobalShortcut
    private var pendingF5: Task<Void, Never>?
    private var keySequence = ShelfShortcutSequence()
    private let waitForSecondPress: () async throws -> Void

    @Published var showShelfWhileHoldingFn = UserDefaults.standard.bool(forKey: Key.showShelfWhileHoldingFn) {
        didSet {
            UserDefaults.standard.set(showShelfWhileHoldingFn, forKey: Key.showShelfWhileHoldingFn)
            refreshFnMonitor()
        }
    }
    @Published var showPointerShelfWhileHoldingFn = UserDefaults.standard.bool(forKey: Key.showPointerShelfWhileHoldingFn) {
        didSet {
            UserDefaults.standard.set(showPointerShelfWhileHoldingFn, forKey: Key.showPointerShelfWhileHoldingFn)
            refreshFnMonitor()
        }
    }
    private var fnMonitor: Timer?
    private var lastFnHeld = false

    private func refreshFnMonitor() {
        stopFnMonitor()
        guard showShelfWhileHoldingFn || showPointerShelfWhileHoldingFn else { return }
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                // Special keys can carry the function flag without Fn being held.
                let held = CGEventSource.keyState(.hidSystemState, key: CGKeyCode(kVK_Function))
                guard held != self.lastFnHeld else { return }
                self.lastFnHeld = held
                WindowManager.shared.setFnShelvesVisible(
                    side: held && self.showShelfWhileHoldingFn,
                    pointer: held && self.showPointerShelfWhileHoldingFn
                )
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        fnMonitor = timer
    }

    private func stopFnMonitor() {
        guard let fnMonitor else { return }
        fnMonitor.invalidate()
        self.fnMonitor = nil
        lastFnHeld = false
        WindowManager.shared.setFnShelvesVisible(side: false, pointer: false)
    }

    private let preferenceKey = Key.shelfGlobalShortcut

    private init(waitForSecondPress: @escaping () async throws -> Void = { try await Task.sleep(for: .milliseconds(300)) }) {
        self.waitForSecondPress = waitForSecondPress
        choice = UserDefaults.standard.string(forKey: preferenceKey)
            .flatMap(ShelfShortcutChoice.init(rawValue:)) ?? .yoink
        clipboardChoice = UserDefaults.standard.string(forKey: clipboardPreferenceKey)
            .flatMap(ClipboardShortcutChoice.init(rawValue:)) ?? .doubleF5
    }

    func start() {
        refreshFnMonitor()
        apply(choice)
        if let pointerShortcut { registerPointerShortcut(pointerShortcut) }
        hotKeys.unregister(.defaultRestore)
        for (id, shortcut) in alternateShortcuts { registerAlternate(shortcut, id: id) }
        refreshDefaultBindings()
    }

    func apply(_ newChoice: ShelfShortcutChoice, rebind: Bool = false) {
        errorMessage = nil
        if !rebind, newChoice == choice, hotKeys.contains(.shelf) { return }
        releaseDefaultPointerRegistration()
        defer { refreshDefaultBindings() }

        if newChoice == .yoink && clipboardChoice == .doubleF5 {
            unregisterClipboard()
        }
        let customBinding = customShelf.map { (key: $0.key, modifiers: $0.modifiers) }
        if let binding = newChoice == .custom ? customBinding : newChoice.binding {
            guard hotKeys.prepare() else {
                errorMessage = String(localized: "shortcuts.startError", defaultValue: "Plupo couldn’t start keyboard shortcut handling.")
                refreshClipboardRegistration()
                return
            }
            guard hotKeys.register(binding, for: .shelf) else {
                errorMessage = String(localized: "shortcuts.conflict", defaultValue: "This shortcut is unavailable. Choose a different one.")
                refreshClipboardRegistration()
                return
            }
        } else {
            hotKeys.unregister(.shelf)
        }

        choice = newChoice
        UserDefaults.standard.set(newChoice.rawValue, forKey: preferenceKey)
        refreshClipboardRegistration()
    }

    func applyClipboard(_ newChoice: ClipboardShortcutChoice, rollback: () -> Void = {}) {
        releaseDefaultPointerRegistration()
        defer { refreshDefaultBindings() }
        let previous = clipboardChoice
        clipboardChoice = newChoice
        refreshClipboardRegistration()
        if let failure = clipboardError {
            clipboardChoice = previous
            rollback()
            refreshClipboardRegistration()
            clipboardError = failure
        } else {
            UserDefaults.standard.set(newChoice.rawValue, forKey: clipboardPreferenceKey)
        }
    }

    private func unregisterClipboard() {
        resetKeySequence()
        hotKeys.unregister(.clipboard)
    }

    private func refreshClipboardRegistration() {
        resetKeySequence()
        clipboardError = nil
        let customBinding = customClipboard.map { (key: $0.key, modifiers: $0.modifiers) }
        guard let binding = clipboardChoice == .custom ? customBinding : clipboardChoice.binding else {
            hotKeys.unregister(.clipboard)
            return
        }
        if clipboardChoice == .doubleF5, choice == .yoink {
            hotKeys.unregister(.clipboard)
            if !hotKeys.contains(.shelf) { clipboardError = String(localized: "shortcuts.toggle.fiveUnavailable", defaultValue: "F5 is unavailable. Choose another shortcut.") }
            return
        }
        guard hotKeys.register(binding, for: .clipboard) else {
            if clipboardChoice == .dropover {
                clipboardError = String(localized: "shortcuts.clipboard.unavailable", defaultValue: "Option–Shift–A is unavailable. On macOS 15 or later, try Control–Option–A.")
            } else {
                clipboardError = String(localized: "shortcuts.conflict", defaultValue: "This shortcut is unavailable. Choose a different one.")
            }
            return
        }
    }

    private func handleHotKey(_ action: HotKeyAction, duration: TimeInterval) {
        guard let binding = hotKeys.binding(for: action) else { return }
        if action == .restore || (!restoreDisabled && restoreShortcut == nil && binding == f5Binding && duration >= 1) {
            resetKeySequence()
            WindowManager.shared.restoreLastRemoved()
            return
        }
        switch action {
        case .pointer, .alternatePointer, .defaultPointer:
            DragDetector.shared.invokePointerShelfShortcut()
            return
        case .alternateShelf:
            WindowManager.shared.toggleShelfWindow()
            return
        case .alternateClipboard:
            WindowManager.shared.addFromClipboard()
            return
        case .restore, .defaultRestore: return
        case .shelf, .clipboard:
            break
        }
        let togglesShelf = action == .shelf
        let isF5 = togglesShelf ? choice == .yoink : clipboardChoice == .doubleF5
        let openedPointer = isF5 && pointerShortcut == nil && !pointerShortcutDisabled
            && DragDetector.shared.invokePointerShelfShortcut()
        let decision = keySequence.press(togglesShelf: togglesShelf,
                                       allowsDoublePress: isF5 && clipboardChoice == .doubleF5,
                                       openedPointerShelf: openedPointer)
        if openedPointer || (isF5 && clipboardChoice == .doubleF5 && decision == .addFromClipboard) {
            pendingF5?.cancel()
            pendingF5 = nil
        }
        dispatch(decision)
    }

    private func dispatch(_ action: ShelfShortcutSequence.Action) {
        switch action {
        case .none: break
        case .toggleShelf: WindowManager.shared.toggleShelfWindow()
        case .addFromClipboard: WindowManager.shared.addFromClipboard()
        case .waitForSecondPress:
            let wait = waitForSecondPress
            pendingF5 = Task { [weak self] in
                do { try await wait() }
                catch { return }
                guard let self, !Task.isCancelled else { return }
                self.pendingF5 = nil
                let result = self.keySequence.timeout()
                self.dispatch(result)
            }
        }
    }

    private func resetKeySequence() {
        pendingF5?.cancel()
        pendingF5 = nil
        keySequence.cancel()
    }

    func stop() {
        stopFnMonitor()
        unregisterClipboard()
        hotKeys.stop()
    }
}
