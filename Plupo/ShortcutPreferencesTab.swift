import SwiftUI

struct ShortcutPreferencesTab: View {
    @ObservedObject var shelfShortcut: ShelfShortcut

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            GroupBox("Global") {
                VStack(spacing: 6) {
                    bindingRow("Toggle Shelf", primary: shelfShortcut.choice == .custom
                               ? shelfShortcut.customShelf?.title ?? String(localized: "Off") : shelfShortcut.choice.displayTitle,
                               canClear: shelfShortcut.choice != .disabled && (shelfShortcut.choice != .custom || shelfShortcut.customShelf != nil),
                               id: ShelfShortcut.HotKeyAction.alternateShelf.rawValue, record: { shelfShortcut.recordCustom(clipboard: false) },
                               clear: { shelfShortcut.apply(.disabled) })
                    bindingRow("Add from Clipboard", primary: shelfShortcut.clipboardChoice == .custom
                               ? shelfShortcut.customClipboard?.title ?? String(localized: "Off") : shelfShortcut.clipboardChoice.title,
                               canClear: shelfShortcut.clipboardChoice != .disabled && (shelfShortcut.clipboardChoice != .custom || shelfShortcut.customClipboard != nil),
                               id: ShelfShortcut.HotKeyAction.alternateClipboard.rawValue, record: { shelfShortcut.recordCustom(clipboard: true) },
                               clear: { shelfShortcut.applyClipboard(.disabled) })
                    bindingRow("Show near pointer during drag", primary: shelfShortcut.pointerShortcutTitle,
                               canClear: !shelfShortcut.pointerShortcutDisabled,
                               id: ShelfShortcut.HotKeyAction.alternatePointer.rawValue, record: { shelfShortcut.recordPointerShortcut() },
                               clear: { shelfShortcut.clearPointerShortcut() })
                    HStack(spacing: 8) {
                        Text("Restore Last Removed").frame(maxWidth: .infinity, alignment: .leading)
                        keyButton(shelfShortcut.restoreShortcutTitle, canClear: !shelfShortcut.restoreDisabled,
                                  record: { shelfShortcut.recordRestoreShortcut() },
                                  clear: { shelfShortcut.setRestoreShortcut(disabled: true) })
                        Color.clear.frame(width: 108, height: 1).accessibilityHidden(true)
                    }
                    ForEach([shelfShortcut.errorMessage, shelfShortcut.clipboardError,
                             shelfShortcut.pointerShortcutError, shelfShortcut.alternateShortcutError,
                             shelfShortcut.restoreShortcutError]
                        .compactMap { $0 }, id: \.self) { error in
                        Text(error).font(.caption).foregroundStyle(.red)
                    }
                    HStack {
                        Button("Restore Global Defaults") {
                            shelfShortcut.clearPointerShortcut()
                            for action in ShelfShortcut.HotKeyAction.alternates { shelfShortcut.clearAlternate(action.rawValue) }
                            shelfShortcut.applyClipboard(.disabled)
                            shelfShortcut.apply(.yoink)
                            shelfShortcut.applyClipboard(.doubleF5)
                            shelfShortcut.setRestoreShortcut(disabled: false)
                        }
                        .buttonStyle(.link)
                        Spacer()
                    }
                }
                .padding(8)
            }

            GroupBox("Menu and Preferences") {
                VStack(spacing: 6) {
                    ForEach(MenuShortcutAction.allCases) { action in
                        let disabled = shelfShortcut.disabledMenuShortcuts.contains(action.rawValue)
                        HStack(spacing: 8) {
                            Text(verbatim: action.localizedTitle).frame(maxWidth: .infinity, alignment: .leading)
                            keyButton(disabled ? String(localized: "Off") : (shelfShortcut.menuShortcuts[action.rawValue]?.title
                                      ?? "⌘" + action.defaultKey.uppercased()), canClear: !disabled,
                                      record: { shelfShortcut.recordMenuShortcut(action) },
                                      clear: { shelfShortcut.disabledMenuShortcuts.insert(action.rawValue) })
                            keyButton(shelfShortcut.menuShortcuts[action.alternateKey]?.title ?? String(localized: "Not set"),
                                      canClear: shelfShortcut.menuShortcuts[action.alternateKey] != nil,
                                      record: { shelfShortcut.recordMenuShortcut(action, alternate: true) },
                                      clear: { shelfShortcut.menuShortcuts.removeValue(forKey: action.alternateKey) })
                        }
                    }
                    if let error = shelfShortcut.menuShortcutError {
                        Text(error).font(.caption).foregroundStyle(.red)
                    }
                    HStack {
                        Button("Restore Menu Defaults") { shelfShortcut.restoreMenuDefaults() }
                        .buttonStyle(.link)
                        Spacer()
                    }
                }
                .padding(8)
            }

            GroupBox("Shelf gestures") {
                VStack(spacing: 6) {
                    fixedBindingRow("Select multiple cards", String(localized: "⌘-click"))
                    fixedBindingRow("Move original files", String(localized: "shortcuts.gesture.move.keys", defaultValue: "⌘ during drag"))
                    fixedBindingRow("Copy files", String(localized: "shortcuts.gesture.copy.keys", defaultValue: "⌥ during drag"))
                    fixedBindingRow("Keep items on shelf", String(localized: "⇧ at drop"))
                }
                .padding(8)
            }
        }
    }

    private func bindingRow(_ action: LocalizedStringKey, primary: String, canClear: Bool, id: UInt32,
                            record: @escaping () -> Void, clear: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Text(action).frame(maxWidth: .infinity, alignment: .leading)
            keyButton(primary, canClear: canClear, record: record, clear: clear)
            keyButton(shelfShortcut.alternateShortcuts[id]?.title ?? String(localized: "Not set"),
                      canClear: shelfShortcut.alternateShortcuts[id] != nil,
                      record: { shelfShortcut.recordAlternate(id) },
                      clear: { shelfShortcut.clearAlternate(id) })
        }
    }

    private func keyButton(_ title: String, canClear: Bool, record: @escaping () -> Void,
                           clear: @escaping () -> Void) -> some View {
        HStack(spacing: 3) {
            Button(action: record) {
                Text(verbatim: title).lineLimit(1).frame(maxWidth: .infinity)
            }
            Button(action: clear) { Image(systemName: "xmark.circle") }
                .buttonStyle(.borderless)
                .disabled(!canClear)
                .accessibilityLabel("Clear shortcut")
        }
        .frame(width: 108)
    }

    private func fixedBindingRow(_ action: LocalizedStringKey, _ keys: String) -> some View {
        HStack(spacing: 8) {
            Text(action).frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: keys).foregroundStyle(.secondary).frame(width: 224)
        }
    }
}
