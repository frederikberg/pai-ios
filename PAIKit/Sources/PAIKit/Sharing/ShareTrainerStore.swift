import Foundation
import Observation

/// "Trainer" in the share sheet: what was shared goes to the trainer's session as one message, and
/// the answer is shown where it was sent from.
///
/// Nothing is kept on disk. A message the server did not take stays in the sheet with its words;
/// trying again sends the same message under the same id, so a lost answer makes no second one.
@Observable
@MainActor
public final class ShareTrainerStore {

    public enum Phase: Equatable, Sendable {
        case editing
        case sending
        /// Sent; `text` is what the trainer has said so far.
        case answering(text: String)
        /// `isComplete` is false when the wait ran out before the trainer finished.
        case answered(text: String, isComplete: Bool)
        case failed(message: String)
    }

    /// The words that go with what was shared: shared text, or a line typed here.
    public var text: String
    public let files: [ShareItem]
    public private(set) var phase: Phase = .editing

    @ObservationIgnored private var ask: TrainerAsk?
    @ObservationIgnored private var sent: TrainerAsk.Sent?
    private let clientMessageId = UUID().uuidString.lowercased()

    public init(sharedText: String?, files: [ShareItem]) {
        self.text = sharedText ?? ""
        self.files = files
    }

    public func start(_ ask: TrainerAsk) {
        self.ask = ask
    }

    public var canSend: Bool {
        guard ask != nil else { return false }
        switch phase {
        case .editing, .failed: return !files.isEmpty || !text.trimmingCharacters(in: .whitespaces).isEmpty
        case .sending, .answering, .answered: return false
        }
    }

    /// Whether the message is with the server, so its words can no longer change.
    public var isSent: Bool { sent != nil }

    /// Sends the message unless it is sent already, then waits for the answer.
    public func send() async {
        guard let ask, canSend else { return }
        do {
            if sent == nil {
                phase = .sending
                var uploads: [PaiFileUpload] = []
                for item in files {
                    let prepare = item.prepare
                    uploads.append(try await Task.detached { try prepare() }.value)
                }
                sent = try await ask.send(text: text, files: uploads, clientMessageId: clientMessageId)
            }
            guard let sent else { return }
            phase = .answering(text: "")
            let reading = try await ask.answer(to: sent) { [weak self] reading in
                await self?.show(reading)
            }
            phase = .answered(text: reading.text, isComplete: reading.isComplete)
        } catch {
            phase = .failed(message: ShareStore.message(for: error))
        }
    }

    private func show(_ reading: TrainerReply.Reading) {
        if case .answering = phase { phase = .answering(text: reading.text) }
    }
}
