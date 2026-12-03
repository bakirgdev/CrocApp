import AppIntents
import Foundation

/// Receives with a code or any link CrocApp opens (`TransferLink`), then
/// returns the files. The incoming-files prompt still appears in the app
/// unless auto-accept is on in Settings: a shortcut does not answer it. The
/// verification words, when either person asked for them, always appear in the
/// app, auto-accept or not.
struct ReceiveIntent: AppIntent {
    static let title: LocalizedStringResource = "Receive with CrocApp"
    static let description = IntentDescription(
        "Receives files with a croc code or a download link and returns them.")
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Code or Link")
    var codeOrLink: String

    @Dependency var controller: TransferController
    @Dependency var outputFolder: OutputFolderStore

    static var parameterSummary: some ParameterSummary {
        Summary("Receive \(\.$codeOrLink) with CrocApp")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> & ProvidesDialog {
        guard let link = TransferLink.parse(codeOrLink) else {
            throw TransferIntentError.notACodeOrLink
        }
        try controller.claimForIntent()
        let started = Date()
        let folder = outputFolder.url
        AppRouter.shared.openReceive()
        controller.start(TransferRequest(link, into: outputFolder))
        let text = try await controller.awaitReceive()
        // The controller let go of a chosen folder when the transfer ended.
        let scoped = outputFolder.isUserSelected && folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        var urls = ReceivedItems.locateFiles(
            names: controller.offeredFileNames, in: folder, since: started)
        if let text { urls.append(try IntentStaging.textFile(text)) }
        let files = urls.map { IntentFile(fileURL: $0) }
        // One key: Localizable.xcstrings varies it by plural ("1 item", "3 items").
        return .result(value: files, dialog: "Received \(files.count) items.")
    }
}
