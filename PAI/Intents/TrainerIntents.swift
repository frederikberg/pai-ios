import AppIntents
import Foundation
import PAIKit
import UniformTypeIdentifiers

/// Send a picture or a question to the Trainer and get its answer back, without opening the app:
/// Shortcuts, or the Action button or Back Tap through a shortcut. With "Take Screenshot" in front
/// of it, a question on screen is answered where it is.
///
/// The message goes to the session the Trainer app shows, so the answer is in its transcript too.
/// The action waits for the answer for as long as the system lets an action run; one that takes
/// longer says so and is read in the app.
struct AskTrainerIntent: AppIntent {
    static var title: LocalizedStringResource { "Ask Trainer" }
    static var description: IntentDescription {
        IntentDescription("Send a screenshot or a question to the Trainer in PAI and get its answer.")
    }
    static var openAppWhenRun: Bool { false }

    @Parameter(title: "Picture", supportedContentTypes: [.image])
    var picture: IntentFile?

    @Parameter(title: "Question")
    var question: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Ask the Trainer about \(\.$picture)") {
            \.$question
        }
    }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let answer: String = try await Self.ask(picture: picture, question: question ?? "")
        return .result(value: answer, dialog: IntentDialog(LocalizedStringResource(stringLiteral: answer)))
    }

    /// Well inside the time the system gives an action that does not open its app.
    private static let timing = TrainerAsk.Timing(pollSeconds: 1, settledReads: 5, maxReads: 22)

    @MainActor
    private static func ask(picture: IntentFile?, question: String) async throws -> String {
        guard let client = AppEnvironment.standaloneClient() else {
            throw TrainerIntentError(message: "PAI is not signed in. Open the app and sign in.")
        }
        let files: [PaiFileUpload] = picture.map { [upload(of: $0)] } ?? []
        let ask = TrainerAsk(backend: client, timing: timing)
        let reading: TrainerReply.Reading
        do {
            let sent = try await ask.send(
                text: question, files: files, clientMessageId: UUID().uuidString.lowercased())
            reading = try await ask.answer(to: sent)
        } catch is TrainerAsk.NothingToSend {
            throw TrainerIntentError(message: "There is nothing to ask: give a picture or a question.")
        } catch {
            throw TrainerIntentError(
                message: (error as? PaiError)?.userMessage ?? "The Trainer could not be reached.")
        }
        if reading.isComplete { return reading.text }
        let rest = "The Trainer is still answering. The rest is in the Trainer in PAI."
        return reading.text.isEmpty ? rest : reading.text + "\n\n" + rest
    }

    /// The picture as the composer would send it: fitted to the size a session reads.
    private static func upload(of picture: IntentFile) -> PaiFileUpload {
        let mimeType: String = picture.type?.preferredMIMEType ?? "image/png"
        let fitted = AttachmentImageFit.apply(data: picture.data, filename: picture.filename, mimeType: mimeType)
        return PaiFileUpload(filename: fitted.filename, mimeType: fitted.mimeType, data: fitted.data)
    }
}

struct TrainerIntentError: Swift.Error, CustomLocalizedStringResourceConvertible {
    let message: String

    var localizedStringResource: LocalizedStringResource { LocalizedStringResource(stringLiteral: message) }
}
