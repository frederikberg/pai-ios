import Foundation

/// Where a take dictates into, read from its draft key. The web's `recordingKindOf` twin.
public enum RecordingKind: Hashable, Sendable {
    case session, todos, feedback, diary, computer, standalone

    /// Every Todos composer's draft key begins with this.
    public static let todosDraftPrefix = DraftKey.local("todos-")
    public static let feedbackDraftPrefix = DraftKey.local("feedback:")

    public static func of(draftKey: String?) -> RecordingKind {
        guard let draftKey else { return .standalone }
        if draftKey.hasPrefix(todosDraftPrefix) { return .todos }
        if draftKey.hasPrefix(feedbackDraftPrefix) { return .feedback }
        if draftKey == SelfReportStore.dictationKey { return .diary }
        if draftKey == ComputerTurnRules.draftKey { return .computer }
        return .session
    }

    /// Whether dictating into this composer opens the record screen on top of it. A session's
    /// composer records in place, beside the conversation its words answer.
    public var recordsOnScreen: Bool {
        switch self {
        case .todos, .feedback, .diary: true
        case .session, .computer, .standalone: false
        }
    }

    /// The place the screen says it is dictating into.
    public var place: String {
        switch self {
        case .todos: "Todos"
        case .feedback: "your feedback"
        case .diary: "your diary entry"
        case .session: "the session"
        case .computer: "Computer"
        case .standalone: "a recording"
        }
    }
}
