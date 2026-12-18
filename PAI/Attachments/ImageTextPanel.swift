import PAIKit
import SwiftUI

/// Which picture's text the file viewer's panel is about: a file on a draft (the switch and the
/// text that will be sent) or a picture of a sent message (the text that was sent, or a button
/// that reads it now). The viewer itself knows nothing of drafts or sessions; it draws what this
/// names.
enum ImageTextPanelTarget: Equatable {
    case draft(key: String, attachmentID: String)
    case sent(sessionID: String, messageID: Int, path: String)

    /// The panel for a picture a transcript row draws, or `nil` where there is none to offer: a
    /// picture OCR cannot read, or one drawn outside a message.
    static func forSentPicture(sessionID: String, messageID: Int?, path: String) -> ImageTextPanelTarget? {
        guard let messageID, ImageTextDisplay.isReadable(filename: path) else { return nil }
        return .sent(sessionID: sessionID, messageID: messageID, path: path)
    }
}

/// The panel at the bottom of the full-screen viewer for a picture that can go to the model as the
/// text read from it.
struct ImageTextPanel: View {
    let target: ImageTextPanelTarget

    var body: some View {
        switch target {
        case .draft(let key, let attachmentID):
            DraftImageTextPanel(key: key, attachmentID: attachmentID)
        case .sent(let sessionID, let messageID, let path):
            SentImageTextPanel(sessionID: sessionID, messageID: messageID, path: path)
        }
    }
}

/// The viewer opened from the composer: the switch "Send as text only" and, once the reading is
/// in, the text the model will get. Nothing while the file is still uploading (it has no server
/// row to switch) or once a message carries it.
private struct DraftImageTextPanel: View {
    let key: String
    let attachmentID: String

    @Environment(DraftStore.self) private var drafts
    @Environment(ToastCenter.self) private var toasts
    @State private var text: String?

    private var row: DraftAttachment? {
        drafts.draft(for: key).attachments.first { $0.id == attachmentID }
    }

    private var isLanded: Bool {
        guard let state = row?.state else { return false }
        return state == "stored" || state == "unclaimed"
    }

    private var asText: Bool { row?.readAs == "text" }
    private var mark: ImageTextDisplay.Mark? { ImageTextDisplay.mark(for: row) }
    private var isReady: Bool { asText && row?.textState == "ready" }
    private var isReading: Bool {
        guard let row else { return false }
        return ImageTextDisplay.isBeingRead(row)
    }

    private var switchBinding: Binding<Bool> {
        Binding(
            get: { asText },
            set: { on in change(to: on ? "text" : "image") }
        )
    }

    var body: some View {
        if isLanded {
            panel
                .task(id: textRequest) { await loadText() }
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Toggle("Send as text only", isOn: switchBinding)
                    .accessibilityIdentifier("send-as-text-switch")
                if isReading {
                    ProgressView().controlSize(.small)
                }
            }
            Text(ImageTextDisplay.switchCaption(asText: asText, mark: mark))
                .font(PaiTypography.caption.font)
                .foregroundStyle(.white.opacity(0.7))
            if isReading {
                Text("Reading the text…")
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(.white.opacity(0.7))
            }
            if isReady, let text {
                ImageTextBlock(text: text)
            }
        }
        .imageTextPanelStyle()
    }

    private func change(to readAs: String) {
        Task {
            if let problem = await drafts.setReadAs(key: key, attachmentId: attachmentID, readAs: readAs) {
                toasts.show(problem, kind: .error)
            }
        }
    }

    /// Changes when the text on the server may have, so a reading that finishes is fetched once.
    private var textRequest: String { "\(isReady)-\(row?.textChars ?? 0)" }

    private func loadText() async {
        guard isReady else {
            text = nil
            return
        }
        text = await drafts.attachmentText(key: key, attachmentId: attachmentID)?.text
    }
}

/// The viewer opened from a picture of a sent message: the text the model was given, or why the
/// picture went as a picture, or a button that reads the text now.
private struct SentImageTextPanel: View {
    let sessionID: String
    let messageID: Int
    let path: String

    @Environment(TranscriptStore.self) private var transcript
    @Environment(AppEnvironment.self) private var environment

    private enum Reading: Equatable {
        case idle
        case reading
        case failedRequest
        case done(ImageText)
    }

    @State private var reading: Reading = .idle

    private var sent: ImageText? {
        let messages = transcript.messages[sessionID] ?? []
        guard let message = messages.first(where: { $0.id == messageID }) else { return nil }
        return MessageRouting.imageTexts(of: message)[path]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let sent, sent.state == "ready" {
                HStack {
                    Text("Sent as text")
                        .font(PaiTypography.bodyEmphasized.font)
                    Spacer()
                    CopyTextButton(text: sent.text)
                }
                ImageTextBlock(text: sent.text)
            } else {
                notSentContent
            }
        }
        .imageTextPanelStyle()
    }

    @ViewBuilder
    private var notSentContent: some View {
        if let sentState = sent?.state, let sentence = ImageTextDisplay.notSentSentence(state: sentState) {
            Text(sentence)
                .font(PaiTypography.caption.font)
                .foregroundStyle(.white.opacity(0.7))
        }
        switch reading {
        case .idle, .failedRequest:
            HStack {
                Button("Show text") { readNow() }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("show-picture-text")
                if reading == .failedRequest {
                    Text("Could not read the text.")
                        .font(PaiTypography.caption.font)
                        .foregroundStyle(PaiPalette.Semantic.errorText)
                }
            }
        case .reading:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Reading the text…")
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(.white.opacity(0.7))
            }
        case .done(let result):
            if result.state == "ready" {
                HStack {
                    Spacer()
                    CopyTextButton(text: result.text)
                }
                ImageTextBlock(text: result.text)
            } else {
                Text(ImageTextDisplay.readNowSentence(state: result.state))
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
    }

    private func readNow() {
        guard let client = environment.connection?.apiClient else { return }
        reading = .reading
        Task {
            do {
                reading = .done(try await client.getAttachmentText(sessionId: sessionID, path: path))
            } catch {
                reading = .failedRequest
            }
        }
    }
}

private struct ImageTextBlock: View {
    let text: String

    var body: some View {
        ScrollView {
            Text(text)
                .font(.system(.footnote, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
        }
        .frame(maxHeight: 220)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityIdentifier("image-text-block")
    }
}

private struct CopyTextButton: View {
    let text: String
    @State private var copied = false

    var body: some View {
        Button {
            UIPasteboard.general.string = text
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(2))
                copied = false
            }
        } label: {
            Label(copied ? "Copied" : "Copy text", systemImage: copied ? "checkmark" : "doc.on.doc")
        }
        .buttonStyle(.bordered)
    }
}

extension View {
    /// The panel's own surface: dark material over the black viewer, whatever the app's appearance.
    fileprivate func imageTextPanelStyle() -> some View {
        padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(.white)
            .background(.regularMaterial)
            .environment(\.colorScheme, .dark)
    }
}
