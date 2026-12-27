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

    /// `messages` as ``TranscriptStore/displayMessages(_:)`` leaves them: a reply with nothing in it
    /// is neither talk nor work.
    ///
    /// `shown` is the conversation last made of the same transcript. A line keeps the id it was first
    /// shown under for as long as that message is part of it: while it grows, when a reply closes it
    /// and when an older page is joined to its start. A line not shown before is named by its first
    /// message while nothing follows it, and by its last one otherwise, the ends that do not move.
    public init(of messages: [Message], shown: Conversation? = nil) {
        rows = Fold(messages, shownLines: shown?.lineIds ?? []).rows
        newestId = messages.last?.id
        lineIds = Set(
            rows.compactMap { row in
                if case .line(let id, _) = row { id } else { nil }
            })
    }

    private let lineIds: Set<Int>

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
        let messages: [Message]
        let shownLines: Set<Int>
        var rows: [ConversationRow] = []

        init(_ messages: [Message], shownLines: Set<Int>) {
            self.messages = messages
            self.shownLines = shownLines
            var parts: [Part] = []
            for (index, message) in messages.enumerated() {
                let part = Conversation.part(of: message)
                if part != .talk {
                    parts.append(part)
                    continue
                }
                close(parts, before: index)
                parts.removeAll(keepingCapacity: true)
                rows.append(.message(message))
            }
            close(parts, before: messages.count)
        }

        /// Ends the run of work whose `parts` stand right before the message at `end`.
        private mutating func close(_ parts: [Part], before end: Int) {
            let start = end - parts.count
            if parts.contains(.work) { return addLine(Array(messages[start..<end]), before: end) }
            var checks: [Message] = []
            var hasFailed = false
            func closeChecks(_ fold: inout Fold, before end: Int) {
                if hasFailed { fold.addLine(checks, before: end) }
                checks = []
                hasFailed = false
            }
            for (offset, part) in parts.enumerated() {
                let message = messages[start + offset]
                switch part {
                case .note:
                    closeChecks(&self, before: start + offset)
                    rows.append(.message(message))
                case .duration: joinDuration(message)
                default:
                    checks.append(message)
                    hasFailed = hasFailed || part == .failed
                }
            }
            closeChecks(&self, before: end)
        }

        private mutating func addLine(_ folded: [Message], before end: Int) {
            let known = folded.first { shownLines.contains($0.id) }
            let named = known ?? (end == messages.count ? folded.first : folded.last)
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
