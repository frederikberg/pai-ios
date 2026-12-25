import Foundation
import Observation

/// What a message's "From this message" dialog offers.
public enum ForkAction: String, Sendable, Equatable {
    case clone, reset
}

/// `POST /api/session/{id}/clone` and `/reset`: the copy or the reset session's row. `launchError`
/// set means the conversation exists but the launch failed; resuming starts it. `removed` is the
/// number of later messages a reset took out, 0 for a clone.
public struct ForkResponse: Codable, Sendable, Equatable {
    public let status: String
    public let session: Session
    public let launchError: String?
    public let removed: Int

    enum CodingKeys: String, CodingKey {
        case status, session, removed
        case launchError = "launch_error"
    }

    public init(status: String, session: Session, launchError: String? = nil, removed: Int = 0) {
        self.status = status
        self.session = session
        self.launchError = launchError
        self.removed = removed
    }
}

public protocol MessageForkApiClient: Sendable {
    func forkSession(sessionId: String, messageId: Int, action: ForkAction) async throws -> ForkResponse
}

extension PaiApiClient: MessageForkApiClient {}

/// The dialog's rules and wording, shared word for word with the web's `MessageForkDialog`.
public enum MessageFork {
    /// Whether a session's messages offer clone and reset: a conversation run by Claude Code with a
    /// conversation of its own. A no-memory session would leave a copy its deletion does not
    /// reach, a transferred one lives elsewhere now, and the transcript of a model that cannot fork
    /// is not Claude Code's. `models` is the catalogue, read as in
    /// ``SessionCompactAndClose/isAvailable(for:models:)``.
    public static func isOffered(for session: Session, models: [SessionModelInfo] = []) -> Bool {
        if let kind = session.kind, kind != .conversation { return false }
        guard session.claudeSessionId != nil, !session.isNoMemory, session.transferredToSessionId == nil
        else { return false }
        return SessionModelInfo.supportsFork(model: session.model, in: models)
    }

    public static let title = "From this message"
    public static let cloneTitle = "Clone from here"
    public static let cloneText =
        "A new session with this conversation up to and including this message. This session stays as it is."
    public static let resetTitle = "Reset to here"

    /// Reset's warning; a running session is told it is stopped first.
    public static func resetText(running: Bool) -> String {
        "This session continues from this message. Everything after it is removed from the conversation and "
            + "from this session\u{2019}s history, and cannot be brought back. Files and other changes it made stay as they are. "
            + "Open decisions asked after it are withdrawn."
            + (running ? " The session is running: it is stopped first, and a turn in progress is cut off." : "")
    }

    /// What the toast after a finished action says.
    public static func toastText(for response: ForkResponse, action: ForkAction) -> String {
        let removed = "\(response.removed) later message\(response.removed == 1 ? "" : "s") removed"
        switch (action, response.launchError) {
        case (.clone, nil): return "Cloned: the new session is open."
        case (.clone, let error?):
            return "Cloned, but the new session did not start: \(error). Resume it to start it."
        case (.reset, nil): return "Reset to that message: \(removed)."
        case (.reset, let error?):
            return "Reset (\(removed)), but the session did not start: \(error). Resume it to start it."
        }
    }
}

/// One dialog's work: runs the chosen action for one message, keeps the answer's row in the
/// session list and holds what the dialog shows meanwhile.
@MainActor
@Observable
public final class MessageForkStore {
    public let sessionId: String
    public let messageId: Int
    public private(set) var busy: ForkAction?
    /// A refusal's own words, shown inside the dialog, which stays open.
    public private(set) var errorMessage: String?

    private let sessionList: SessionListStore
    private let api: MessageForkApiClient

    public init(sessionId: String, messageId: Int, sessionList: SessionListStore, api: MessageForkApiClient) {
        self.sessionId = sessionId
        self.messageId = messageId
        self.sessionList = sessionList
        self.api = api
    }

    /// The answer, or `nil` when the server refused (``errorMessage`` says why).
    public func run(_ action: ForkAction) async -> ForkResponse? {
        guard busy == nil else { return nil }
        busy = action
        errorMessage = nil
        defer { busy = nil }
        do {
            let response = try await api.forkSession(sessionId: sessionId, messageId: messageId, action: action)
            sessionList.adoptForked(response.session)
            return response
        } catch {
            errorMessage =
                (error as? PaiError)?.userMessage ?? "\(action == .clone ? "Clone" : "Reset") failed"
            return nil
        }
    }
}
