import AppIntents
import Foundation

struct AddClipboardToPlupoIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Clipboard to Plupo"
    static let description = IntentDescription("Put the current clipboard contents onto the Plupo shelf.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        if WindowManager.shared.addFromClipboard() {
            return .result(dialog: "Added clipboard contents to Plupo.")
        }
        throw CocoaError(.fileReadUnsupportedScheme)
    }
}
