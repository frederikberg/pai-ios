import PAIKit
import SwiftUI

/// "Trainer" in the share sheet: what was shared goes to the trainer's session as one message, and
/// the answer is read here, without leaving the app it was shared from. A message the server did
/// not take stays here with a Try again.
struct ShareTrainerSection: View {
    @Bindable var trainer: ShareTrainerStore
    let close: () -> Void

    var body: some View {
        Section("Trainer") {
            switch trainer.phase {
            case .editing:
                compose(problem: nil)
            case .failed(let message):
                compose(problem: message)
            case .sending:
                waiting("Sending")
            case .answering(let text):
                if text.isEmpty {
                    waiting("Sent. Waiting for the answer")
                } else {
                    answer(text)
                    waiting("Still answering")
                }
            case .answered(let text, let isComplete):
                answer(text.isEmpty ? "The Trainer has not answered yet." : text)
                if !isComplete {
                    Text("The answer may not be finished. The rest is in the Trainer in PAI.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Button("Done", action: close)
                    .accessibilityIdentifier("share-trainer-done")
            }
        }
    }

    @ViewBuilder
    private func compose(problem: String?) -> some View {
        if !trainer.files.isEmpty {
            Label(ShareWording.files(trainer.files), systemImage: "paperclip").font(.footnote)
        }
        TextField("Add a question (optional)", text: $trainer.text, axis: .vertical)
            .lineLimit(1...4)
            .disabled(trainer.isSent)
        if let problem {
            Text(problemLine(problem)).font(.footnote).foregroundStyle(.secondary)
        }
        Button {
            Task { await trainer.send() }
        } label: {
            if problem != nil {
                Label(trainer.isSent ? "Read the answer" : "Try again", systemImage: "arrow.clockwise")
            } else {
                Label("Send to Trainer", systemImage: Sign.trainer.symbol)
            }
        }
        .disabled(!trainer.canSend)
        .accessibilityIdentifier("share-send-trainer")
    }

    private func problemLine(_ problem: String) -> String {
        trainer.isSent ? "Sent, but the answer could not be read: \(problem)" : "Not sent: \(problem)"
    }

    private func waiting(_ words: String) -> some View {
        HStack(spacing: 8) {
            ProgressView()
            Text(words).font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func answer(_ text: String) -> some View {
        Text(Self.styled(text))
            .textSelection(.enabled)
            .accessibilityIdentifier("share-trainer-answer")
    }

    /// The answer with its inline markdown drawn (bold, code), line breaks kept.
    private static func styled(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}
