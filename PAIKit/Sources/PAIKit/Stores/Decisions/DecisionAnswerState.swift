import Foundation
import Observation

/// Where a decision's answer is, as every card, pin line and Open items row shows it.
public enum DecisionAnswerState: Equatable, Sendable {
    case open
    /// A line of the session's draft answers it; sending the draft answers the decision.
    case inMessage(String)
    case answered(String?)
    case withdrawn
    /// Taken over by another session.
    case moved(DecisionMovedTo?)

    public static func of(_ decision: Decision, draftAnswer: String?) -> DecisionAnswerState {
        switch decision.state {
        case .open: return draftAnswer.map { .inMessage($0) } ?? .open
        case .answered: return .answered(decision.answer)
        case .moved: return .moved(decision.movedTo)
        case .withdrawn, .dismissed, .todo, .unrecognized: return .withdrawn
        }
    }

    /// The words a chip says.
    public var label: String {
        switch self {
        case .open: "open"
        case .inMessage(let answer): "in your message: \(answer)"
        case .answered(let answer): answer.map { "answered: \($0)" } ?? "answered"
        case .withdrawn: "withdrawn"
        case .moved(let to):
            to.flatMap { target in target.number.map { "moved to D\($0) in \(target.sessionTitle ?? "another owner")" }
            }
                ?? "moved"
        }
    }
}

extension DecisionAnswerState {
    /// The draft's answer for `decision` when it is none of the offered options.
    @MainActor
    public static func ownWords(_ decision: Decision, store: DecisionsStore, drafts: ComposerDrafts) -> String? {
        guard let answer = store.answerInDraft(decision, drafts: drafts), !decision.options.contains(answer) else {
            return nil
        }
        return answer
    }

    /// The server's own words for a refusal, else the fallback.
    public static func message(for error: Error, fallback: String) -> String {
        if let error = error as? PaiError {
            if case .http(409, _) = error { return "This decision was answered, withdrawn or changed meanwhile." }
            return error.userMessage
        }
        return fallback
    }
}
