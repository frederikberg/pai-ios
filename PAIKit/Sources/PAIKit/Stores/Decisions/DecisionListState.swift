import Foundation
import Observation

/// What one surface listing decisions (the pin, a group in Open items) holds for itself: which
/// lines are open, whether a Dismiss is in flight and what the last attempt said. The answers
/// themselves are lines of each session's draft (``AnswerLines``), so every surface shows the same.
///
/// Other… is an answer like the options: its field's text is the line's answer as typed, so an
/// empty field is no answer.
@MainActor
@Observable
public final class DecisionListState {
    public private(set) var expanded: Set<String> = []
    /// The decisions whose Other… was chosen here and whose text field is therefore open.
    public private(set) var writing: Set<String> = []
    public private(set) var errorMessage: String?

    public init() {}

    public func toggleExpanded(_ decision: Decision) {
        if expanded.contains(decision.id) { expanded.remove(decision.id) } else { expanded.insert(decision.id) }
    }

    public func isExpanded(_ decision: Decision) -> Bool { expanded.contains(decision.id) }

    /// Whether Other… is the chosen answer: chosen here, or a line whose answer is none of the
    /// options.
    public func isOtherChosen(_ decision: Decision, store: DecisionsStore, drafts: ComposerDrafts) -> Bool {
        writing.contains(decision.id) || Self.ownWords(decision, store: store, drafts: drafts) != nil
    }

    /// The draft's answer for `decision` when it is none of the offered options.
    public static func ownWords(_ decision: Decision, store: DecisionsStore, drafts: ComposerDrafts) -> String? {
        guard let answer = store.answerInDraft(decision, drafts: drafts), !decision.options.contains(answer) else {
            return nil
        }
        return answer
    }

    /// Chooses Other…, or closes it and removes its line when it is already chosen.
    public func toggleOther(_ decision: Decision, store: DecisionsStore, drafts: ComposerDrafts) {
        if isOtherChosen(decision, store: store, drafts: drafts) {
            writing.remove(decision.id)
            if Self.ownWords(decision, store: store, drafts: drafts) != nil {
                store.write(nil, for: decision, drafts: drafts)
            }
            return
        }
        writing.insert(decision.id)
    }

    /// Picks an option, which closes Other…; picking the one in the message again removes it.
    public func choose(_ option: String, for decision: Decision, store: DecisionsStore, drafts: ComposerDrafts) {
        writing.remove(decision.id)
        store.choose(option, for: decision, drafts: drafts)
    }

    public func withdraw(_ decision: Decision, store: DecisionsStore) async {
        errorMessage = nil
        do {
            try await store.withdraw(decision)
        } catch {
            errorMessage = Self.message(for: error, fallback: "Could not dismiss this decision")
        }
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
            to.flatMap { target in target.number.map { "moved to D\($0) in \(target.sessionTitle ?? "another owner")" } }
                ?? "moved"
        }
    }
}

/// The counts the collapsed pin shows: "8 decisions · 5 open · 3 in your message · 1 blocks".
public struct DecisionPinSummary: Equatable, Sendable {
    public let total: Int
    public let open: Int
    public let inMessage: Int
    public let blocking: Int

    public init(decisions: [Decision], answers: [Int: String]) {
        let pending = decisions.filter { $0.state == .open }
        total = pending.count
        inMessage = pending.filter { answers[$0.number] != nil }.count
        open = total - inMessage
        blocking = pending.filter(\.blocks).count
    }

    public var headline: String { total == 1 ? "1 decision" : "\(total) decisions" }
}
