import Foundation

/// One row of a transcript that shows the conversation and folds the work between into lines.
public enum ConversationRow: Equatable, Sendable {
    case message(Message)
    /// A run of work. `messages` are the rows it folds, in order; `id` is one of theirs.
    case line(id: Int, messages: [Message])

    public var id: Int {
        switch self {
        case .message(let message): message.id
        case .line(let id, _): id
        }
    }
}

/// A transcript folded into conversation and work: the rows, and which row stands for a message.
///
/// The rules are the web's (`conversationRows.ts`), held to them by the shared cases
/// (`Tests/PAIKitTests/Resources/conversation-rows-cases.json`, a byte-identical copy of
/// pai-cloud's `shared/conversation-rows-cases.json`).
public final class Conversation {
    public let rows: [ConversationRow]
    /// The newest message the full transcript would draw, which may be one no row here shows.
    public let newestId: Int?

    /// Folds the messages a session has loaded, oldest first. One no view displays, a reply with
    /// nothing in it, is neither talk nor work.
    ///
    /// `previous` is the conversation last made of the same session. A line keeps the id it was first
    /// shown under for as long as that message is part of it: while it grows, when a reply closes it
    /// and when an older page is joined to its start. A line not shown before is named by its first
    /// message while nothing follows it, and by its last one otherwise, the ends that do not move.
    ///
    /// Messages that only arrived at the end of what `previous` was made of are folded on from there,
    /// so an arrival costs the same whether a page is loaded or a whole day.
    ///
    /// - Parameter reading: The message as this reader reads it.
    public init(
        of loaded: [Message], continuing previous: Conversation? = nil, reading: (Message) -> Message = { $0 }
    ) {
        var fold = Fold(shownLines: previous?.lineIds ?? [])
        var folded = 0
        if let previous, previous.isStart(of: loaded) {
            fold = previous.fold
            fold.shownLines = previous.lineIds
            folded = previous.loadedCount
        }
        var newestId = folded > 0 ? previous?.newestId : nil
        for message in loaded[folded...] where TranscriptStore.isDisplayable(message) {
            fold.add(reading(message))
            newestId = message.id
        }
        self.fold = fold
        self.newestId = newestId
        rows = fold.closed()
        lineIds = Set(
            rows.compactMap { row in
                if case .line(let id, _) = row { id } else { nil }
            })
        loadedCount = loaded.count
        firstLoadedId = loaded.first?.id
        lastLoadedId = loaded.last?.id
    }

    /// The fold with its last run still open, which is where it goes on.
    private let fold: Fold
    private let lineIds: Set<Int>
    private let loadedCount: Int
    private let firstLoadedId: Int?
    private let lastLoadedId: Int?

    /// Whether `loaded` begins with exactly the messages this was made of. Their ids rise without a
    /// gap being closed later, so the same ends at the same places are the same stretch.
    private func isStart(of loaded: [Message]) -> Bool {
        loadedCount > 0 && loaded.count >= loadedCount && loaded[0].id == firstLoadedId
            && loaded[loadedCount - 1].id == lastLoadedId
    }

    // MARK: - Which row stands for a message

    private lazy var own: [Int: Int] = {
        var own: [Int: Int] = [:]
        for row in rows {
            switch row {
            case .message(let message): own[message.id] = message.id
            case .line(let id, let messages): for message in messages { own[message.id] = id }
            }
        }
        return own
    }()

    /// The row that shows the message: its own, or the line that folds it. A message no row shows (a
    /// check that passed) stands for the row before it, or the first one. `nil` without rows.
    public func showing(_ messageId: Int) -> Int? {
        own[messageId] ?? before(messageId)
    }

    /// The row a reader who was at the message is at. A turn's length is folded into the line above
    /// the answer but was read below the answer, so it stands for the answer here.
    public func at(_ messageId: Int) -> Int? {
        guard let before = before(messageId) else { return nil }
        return own[messageId].map { max($0, before) } ?? before
    }

    /// Whether the message is a row of its own here.
    public func isRow(_ messageId: Int) -> Bool {
        own[messageId] == messageId && !lineIds.contains(messageId)
    }

    /// The first message `rowId`'s row holds: the message itself, or the oldest one its line folds.
    public func firstMessage(ofRow rowId: Int) -> Int? {
        for case .line(id: rowId, let messages) in rows { return messages.first?.id }
        return own[rowId] == rowId ? rowId : nil
    }

    /// Ids rise down the list: a line's is one of its own messages'.
    private func before(_ messageId: Int) -> Int? {
        var low = 0
        var high = rows.count
        while low < high {
            let middle = (low + high) / 2
            if rows[middle].id <= messageId { low = middle + 1 } else { high = middle }
        }
        return rows.isEmpty ? nil : rows[max(0, low - 1)].id
    }
}

extension Conversation {

    /// Whether the message is a row of its own whatever stands around it.
    public static func isTalk(_ message: Message) -> Bool { part(of: message) == .talk }

    /// Whether the message is something done, as opposed to what was said, noted or checked.
    static func isWork(_ message: Message) -> Bool { part(of: message) == .work }

    /// What somebody said, or that marks where the conversation was cut or resumed.
    private static let talkSubtypes: Set<String> = [
        "resent", "pai_message", "agent_message", "command", "scheduled", "interrupt", "compact", "compact_summary",
    ]

    /// `talk` is always a row of its own. The rest is folded, by what a run of it amounts to: `work`
    /// makes a line; a `note` (a command's output, a skill's text, anything unknown) joins the work
    /// it stands beside and is a row where there is none, being then the answer to what was typed; a
    /// `check` that passed and a turn's `duration` draw nothing by themselves, a check that `failed`
    /// makes a line.
    fileprivate enum Part {
        case talk, work, note, check, failed, duration
    }

    fileprivate static func part(of message: Message) -> Part {
        if message.type == .assistant { return TranscriptStore.hasVisibleText(message.content) ? .talk : .work }
        if message.type == .toolResult { return message.notificationMarker?.isEmpty == false ? .talk : .work }
        if let subtype = message.subtype, talkSubtypes.contains(subtype) { return .talk }
        if message.type == .user {
            return message.subtype == nil && MessageDisplay.legacyLocalCommandTag(message.content ?? "") == nil
                ? .talk : .note
        }
        if message.subtype == "duration" { return .duration }
        if message.subtype == "hook", let hooks = message.hookSummary {
            return hooks.hasErrors || hooks.preventedContinuation ? .failed : .check
        }
        return .note
    }

    private struct Fold {
        var shownLines: Set<Int>
        /// Every row before the open run.
        private var rows: [ConversationRow] = []
        /// What has come since the last thing said.
        private var run: [Message] = []
        private var parts: [Part] = []

        init(shownLines: Set<Int>) { self.shownLines = shownLines }

        mutating func add(_ message: Message) {
            let part = Conversation.part(of: message)
            if part == .talk {
                closeRun(isLast: false)
                rows.append(.message(message))
            } else {
                run.append(message)
                parts.append(part)
            }
        }

        /// The rows with nothing following the open run.
        func closed() -> [ConversationRow] {
            var fold = self
            fold.closeRun(isLast: true)
            return fold.rows
        }

        private mutating func closeRun(isLast: Bool) {
            defer {
                run = []
                parts = []
            }
            if parts.contains(.work) { return addLine(run, isLast: isLast) }
            var checks: [Message] = []
            var hasFailed = false
            func closeChecks(_ fold: inout Fold, isLast: Bool) {
                if hasFailed { fold.addLine(checks, isLast: isLast) }
                checks = []
                hasFailed = false
            }
            for (message, part) in zip(run, parts) {
                switch part {
                case .note:
                    closeChecks(&self, isLast: false)
                    rows.append(.message(message))
                case .duration: joinDuration(message)
                default:
                    checks.append(message)
                    hasFailed = hasFailed || part == .failed
                }
            }
            closeChecks(&self, isLast: isLast)
        }

        private mutating func addLine(_ folded: [Message], isLast: Bool) {
            let known = folded.first { shownLines.contains($0.id) }
            let named = known ?? (isLast ? folded.first : folded.last)
            if let named { rows.append(.line(id: named.id, messages: folded)) }
        }

        /// A duration comes after the answer, and belongs to the work above that answer in the same
        /// turn.
        private mutating func joinDuration(_ duration: Message) {
            for index in rows.indices.reversed() {
                switch rows[index] {
                case .message(let message):
                    if message.type == .user, Conversation.isTalk(message) { return }
                case .line(let id, let messages):
                    guard messages.contains(where: { Conversation.part(of: $0) == .work }) else { continue }
                    rows[index] = .line(id: id, messages: messages + [duration])
                    return
                }
            }
        }
    }
}
