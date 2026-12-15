import AppIntents
import Foundation

struct AddClipboardToPlupoIntent: AppIntent {
    static let title: LocalizedStringResource = LocalizedStringResource("import.clipboard.title", defaultValue: "Add Clipboard to Plupo")
    static let description = IntentDescription(LocalizedStringResource("import.clipboard.description", defaultValue: "Put the current clipboard contents onto the Plupo shelf."))
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        if WindowManager.shared.addFromClipboard() {
            return .result(dialog: IntentDialog(LocalizedStringResource("import.clipboard.success", defaultValue: "Added clipboard contents to Plupo.")))
        }
        throw CocoaError(.fileReadUnsupportedScheme)
    }
}
