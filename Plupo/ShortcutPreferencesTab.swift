import SwiftUI

struct ShortcutPreferencesTab: View {
    @ObservedObject var shelfShortcut: ShelfShortcut

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            GroupBox("Global") {
                VStack(spacing: 6) {
                    bindingRow("Toggle Shelf", primary: shelfShortcut.choice == .custom
                               ? shelfShortcut.customShelf?.title ?? "Off" : shelfShortcut.choice.rawValue,
                               id: ShelfShortcut.HotKeyAction.alternateShelf.rawValue, record: { shelfShortcut.recordCustom(clipboard: false) },
                               clear: { shelfShortcut.apply(.disabled) })
                    bindingRow("Add from Clipboard", primary: shelfShortcut.clipboardChoice == .custom
                               ? shelfShortcut.customClipboard?.title ?? "Off" : shelfShortcut.clipboardChoice.title,
                               id: ShelfShortcut.HotKeyAction.alternateClipboard.rawValue, record: { shelfShortcut.recordCustom(clipboard: true) },
                               clear: { shelfShortcut.applyClipboard(.disabled) })
                    bindingRow("Show near pointer during drag", primary: shelfShortcut.pointerShortcutTitle,
                               id: ShelfShortcut.HotKeyAction.alternatePointer.rawValue, record: { shelfShortcut.recordPointerShortcut() },
                               clear: { shelfShortcut.clearPointerShortcut() })
                    HStack(spacing: 8) {
                        Text("Restore Last Removed").frame(maxWidth: .infinity, alignment: .leading)
                        keyButton(shelfShortcut.restoreShortcutTitle,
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
                            Text(action.rawValue).frame(maxWidth: .infinity, alignment: .leading)
                            keyButton(disabled ? "Off" : (shelfShortcut.menuShortcuts[action.rawValue]?.title
                                      ?? "⌘" + action.defaultKey.uppercased()),
                                      record: { shelfShortcut.recordMenuShortcut(action) },
                                      clear: { shelfShortcut.disabledMenuShortcuts.insert(action.rawValue) })
                            keyButton(shelfShortcut.menuShortcuts[action.alternateKey]?.title ?? "Not set",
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
                    fixedBindingRow("Select multiple cards", "⌘-click")
                    fixedBindingRow("Move original files", "⌘ during drag")
                    fixedBindingRow("Copy files", "⌥ during drag")
                    fixedBindingRow("Keep items on shelf", "⇧ at drop")
                }
                .padding(8)
            }
        }
    }

    private func bindingRow(_ action: String, primary: String, id: UInt32,
                            record: @escaping () -> Void, clear: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Text(action).frame(maxWidth: .infinity, alignment: .leading)
            keyButton(primary, record: record, clear: clear)
            keyButton(shelfShortcut.alternateShortcuts[id]?.title ?? "Not set",
                      record: { shelfShortcut.recordAlternate(id) },
                      clear: { shelfShortcut.clearAlternate(id) })
        }
    }

    private func keyButton(_ title: String, record: @escaping () -> Void,
                           clear: @escaping () -> Void) -> some View {
        HStack(spacing: 3) {
            Button(action: record) {
                Text(title).lineLimit(1).frame(maxWidth: .infinity)
            }
            Button(action: clear) { Image(systemName: "xmark.circle") }
                .buttonStyle(.borderless)
                .disabled(title == "Off" || title == "Not set")
                .accessibilityLabel("Clear shortcut")
        }
        .frame(width: 108)
    }

    private func fixedBindingRow(_ action: String, _ keys: String) -> some View {
        HStack(spacing: 8) {
            Text(action).frame(maxWidth: .infinity, alignment: .leading)
            Text(keys).foregroundStyle(.secondary).frame(width: 224)
        }
    }
}
