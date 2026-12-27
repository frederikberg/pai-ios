import Foundation

/// The conversation that waits for the person, shown as a card under the start screen's tiles.
public struct WaitingConversation: Sendable, Equatable {
    public let sessionId: String
    /// The blocker's question — what PAI asked and cannot continue without.
    public let question: String
    /// The session's own title.
    public let title: String

    public init(sessionId: String, question: String, title: String) {
        self.sessionId = sessionId
        self.question = question
        self.title = title
    }
}

/// The rule for which conversation the start screen puts in front of the person.
public enum WaitingConversationRule {
    /// The first session whose display state is blocked and whose blocker is not a sign-in
    /// prompt — a session waiting for the service to be signed in again is not the person's
    /// to answer. A hidden session is not in the list, so no card opens one. Nil when none waits.
    public static func first(sessions: [Session]) -> WaitingConversation? {
        sessions.first { session in
            session.displayState == .blocked && session.blocker?.kind != .loginRequired && !session.isHidden
        }.map { session in
            let title = session.title ?? "New session"
            let question = session.blocker?.question.trimmingCharacters(in: .whitespacesAndNewlines)
            if let question, !question.isEmpty {
                return WaitingConversation(sessionId: session.id, question: question, title: title)
            }
            return WaitingConversation(sessionId: session.id, question: title, title: title)
        }
    }
}
