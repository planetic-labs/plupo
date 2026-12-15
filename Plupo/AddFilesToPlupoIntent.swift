import AppIntents
import Foundation

struct AddFilesToPlupoIntent: AppIntent {
    static let title: LocalizedStringResource = LocalizedStringResource("import.files.title", defaultValue: "Add Files to Plupo")
    static let description = IntentDescription(LocalizedStringResource("import.files.description", defaultValue: "Put files from a previous Shortcuts action onto the Plupo shelf."))
    static let openAppWhenRun = true

    @Parameter(title: LocalizedStringResource("import.files.parameter", defaultValue: "Files"))
    var files: [IntentFile]

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        var remaining = PlupoTemporaryFiles.maximumBatchBytes
        var urls: [URL] = []
        for file in files.prefix(PlupoTemporaryFiles.maximumImportItems) {
            let limit = min(remaining, PlupoTemporaryFiles.maximumImportBytes)
            guard limit > 0 else { break }
            let data: Data?
            if let url = file.fileURL {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                data = PlupoTemporaryFiles.readImportData(url, limit: limit)
            } else {
                data = file.data
            }
            guard let data, data.count <= limit,
                  let copy = PlupoTemporaryFiles.writeExport(data, itemID: UUID(), fileName: file.filename, kind: .imported)
            else { continue }
            remaining -= data.count
            urls.append(copy)
        }
        guard !urls.isEmpty else { throw CocoaError(.fileReadUnsupportedScheme) }
        WindowManager.shared.addOpenedFiles(urls)
        if urls.count < files.count {
            return .result(dialog: IntentDialog(LocalizedStringResource("import.files.partialSuccess", defaultValue: "Added \(urls.count) of \(files.count) files to Plupo.")))
        }
        return .result(dialog: IntentDialog(LocalizedStringResource("import.files.success", defaultValue: "Added \(urls.count) files to Plupo.")))
    }
}
