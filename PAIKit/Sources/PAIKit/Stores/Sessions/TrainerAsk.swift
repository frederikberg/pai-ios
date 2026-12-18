import Foundation

/// What asking the trainer needs from the backend.
public protocol TrainerAskBackend: Sendable {
    func getAppSession(appId: String) async throws -> AppSessionResponse
    func getMessages(sessionId: String, page: MessagesPage) async throws -> [Message]
    func sendToSession(
        sessionId: String, message: String, clientMessageId: String, files: [PaiFileUpload]
    ) async throws -> PostMessageResponse
}

extension PaiApiClient: TrainerAskBackend {
    public func sendToSession(
        sessionId: String, message: String, clientMessageId: String, files: [PaiFileUpload]
    ) async throws -> PostMessageResponse {
        try await postMessage(
            sessionId: sessionId, message: message, clientMessageId: clientMessageId, files: files)
    }
}

/// The trainer's answer to one message, read from the transcript rows that follow it.
public enum TrainerReply {

    public struct Reading: Equatable, Sendable {
        /// What the trainer has said so far, as prose.
        public let text: String
        /// The turn that answers the message has ended.
        public let isComplete: Bool
        /// The newest row is something the trainer said, with no tool running behind it.
        public let restsOnText: Bool

        public static let nothingYet = Reading(text: "", isComplete: false, restsOnText: false)
    }

    /// `messages` are the session's rows after the send, oldest first; `outboxId` is the send's own
    /// id (``PostMessageResponse/messageId``), which the transcript row confirming it carries.
    ///
    /// The answer is everything the trainer says from that row to the end of its turn: the turn's
    /// closing `system` row, or the row confirming a later send.
    public static func read(_ messages: [Message], answering outboxId: Int) -> Reading {
        guard let start = messages.firstIndex(where: { $0.outboxId == outboxId }) else { return .nothingYet }
        var said: [String] = []
        var isComplete = false
        var restsOnText = false
        for message in messages[(start + 1)...] {
            if let other = message.outboxId, other != outboxId {
                isComplete = true
                break
            }
            if message.type == .system, turnEndSubtypes.contains(message.subtype ?? ""), !said.isEmpty {
                isComplete = true
                break
            }
            if message.type == .assistant {
                let text = PlaybackModel.replyText(message.content)
                if !text.isEmpty { said.append(text) }
                restsOnText = !text.isEmpty && (message.toolCalls ?? []).isEmpty
            } else if message.type == .toolResult {
                restsOnText = false
            }
        }
        return Reading(text: said.joined(separator: "\n\n"), isComplete: isComplete, restsOnText: restsOnText)
    }

    /// The `system` rows a finished turn leaves: its stop hook's summary and its duration.
    private static let turnEndSubtypes: Set<String> = ["hook", "duration"]
}

/// Sends one message to the trainer's session and reads the answer back, with no screen of the
/// app open: what the share sheet's Trainer and the Ask Trainer action both do.
public struct TrainerAsk: Sendable {

    /// A message the server has taken.
    public struct Sent: Equatable, Sendable {
        public let sessionId: String
        public let outboxId: Int
        /// The session's newest row before the send; the answer is read from the rows after it.
        public let afterMessageId: Int
    }

    public struct Timing: Sendable {
        public var pollSeconds: Double
        /// Reads in a row with nothing new, the newest row being the trainer's own words, after
        /// which the answer counts as given. Covers a session whose turns leave no closing row.
        public var settledReads: Int
        /// Reads after which waiting stops with whatever has arrived.
        public var maxReads: Int

        public init(pollSeconds: Double = 1, settledReads: Int = 8, maxReads: Int = 180) {
            self.pollSeconds = pollSeconds
            self.settledReads = settledReads
            self.maxReads = maxReads
        }
    }

    public struct NothingToSend: Error, Equatable {}

    private let backend: any TrainerAskBackend
    private let timing: Timing
    private let pause: @Sendable (Double) async -> Void

    public init(
        backend: any TrainerAskBackend, timing: Timing = Timing(),
        pause: @escaping @Sendable (Double) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
    ) {
        self.backend = backend
        self.timing = timing
        self.pause = pause
    }

    /// Sends `text` and `files` as one message to the session the Trainer app shows. A closed
    /// session is started by the message. `clientMessageId` is made once per message, so sending
    /// it again after a lost answer is the same message.
    public func send(text: String, files: [PaiFileUpload], clientMessageId: String) async throws -> Sent {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty || !files.isEmpty else { throw NothingToSend() }
        let session = try await backend.getAppSession(appId: AppRegistry.trainerID).session
        let newest = try await backend.getMessages(sessionId: session.id, page: .tail(limit: 1))
        let answer = try await backend.sendToSession(
            sessionId: session.id, message: words, clientMessageId: clientMessageId, files: files)
        return Sent(
            sessionId: session.id, outboxId: answer.messageId, afterMessageId: newest.map(\.id).max() ?? 0)
    }

    /// Reads the answer once.
    public func read(_ sent: Sent) async throws -> TrainerReply.Reading {
        let rows = try await backend.getMessages(
            sessionId: sent.sessionId, page: .after(id: sent.afterMessageId, limit: Self.pageSize))
        return TrainerReply.read(rows, answering: sent.outboxId)
    }

    /// Reads until the answer is given, calling `onProgress` whenever more of it has arrived.
    /// Answers what there is when the wait runs out; `isComplete` says which. A read that fails is
    /// tried again on the next round, and only a wait made of nothing but failures throws.
    public func answer(
        to sent: Sent, onProgress: @Sendable (TrainerReply.Reading) async -> Void = { _ in }
    ) async throws -> TrainerReply.Reading {
        var last = TrainerReply.Reading.nothingYet
        var unchanged = 0
        var lastError: Error?
        for round in 0..<timing.maxReads {
            if round > 0 { await pause(timing.pollSeconds) }
            if Task.isCancelled { break }
            let reading: TrainerReply.Reading
            do {
                reading = try await read(sent)
                lastError = nil
            } catch {
                lastError = error
                continue
            }
            if reading == last {
                unchanged += 1
            } else {
                unchanged = 0
                last = reading
                await onProgress(reading)
            }
            if reading.isComplete { return reading }
            if reading.restsOnText, unchanged >= timing.settledReads {
                return TrainerReply.Reading(text: reading.text, isComplete: true, restsOnText: true)
            }
        }
        if last == .nothingYet, let lastError { throw lastError }
        return last
    }

    private static let pageSize = 200
}
