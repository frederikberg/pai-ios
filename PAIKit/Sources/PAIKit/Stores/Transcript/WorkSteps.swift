import Foundation

/// One entry of the steps of a run of work, in the order things happened.
public enum StepsEntry: Equatable, Sendable {
    /// A row the full view draws for this stretch, drawn the same way.
    case step(Message)
    /// What PAI or the reader wrote between or after the steps, said in a few words: the message itself
    /// is in the conversation.
    case wrote(Message)

    public var message: Message {
        switch self {
        case .step(let message), .wrote(let message): message
        }
    }

    /// The message it stands for. A reply that also calls a tool gives two entries with one id.
    public var id: Int { message.id }

    /// Its own id in a list of steps.
    public var rowId: Int {
        switch self {
        case .step(let message): message.id
        case .wrote(let message): -message.id
        }
    }
}

/// What the steps opened on a line show.
///
/// The rules are the web's (`workSteps.ts`), and so are the cases they are tested by.
public struct StepsContent: Equatable, Sendable {
    public var entries: [StepsEntry] = []
    /// The lines whose work is in it, first to last.
    public var lineIds: [Int] = []
    /// The message that says how long the turn took, which is no entry; `nil` while there is none.
    public var length: Message?
    /// Nothing that comes after belongs to the same turn.
    public var isEnded = false

    /// What the steps opened on the line that folds the message `id` show, or `nil` when no line does.
    ///
    /// On their own they are that one line's work. `onward`, opened on the newest work of a running turn,
    /// they take in what follows as well: what is written in between, as words, and the steps of the
    /// later lines. A turn ends at its length, which the server writes last (`loaded` has it also where
    /// no line took it in), and at an interrupt, which is shown. Not every engine writes a length, so it
    /// also ends where that can be told without: between a reply and what somebody says or a schedule
    /// writes next, for what is sent into a running turn is read after a step and never after its answer;
    /// and where the session stood still in between. `rests` has the newest message there was each time
    /// it was seen to. Nothing that arrives later changes where a turn already ended.
    public init?(
        of rows: [ConversationRow], holding id: Int, onward: Bool, loaded: [Message] = [], rests: [Int] = []
    ) {
        guard let start = rows.firstIndex(where: { $0.id == id }) ?? rows.firstIndex(where: { $0.folds(id) }),
            case .line(_, let opened) = rows[start],
            let first = opened.first
        else { return nil }
        let length = onward ? Self.length(after: first.id, in: loaded) : nil
        let end = length?.id ?? .max
        // The newest message taken in, and whether nothing was done or said since a reply; a check runs
        // after one.
        var lastId = 0
        var isAnswered = false
        // Over before anything that says how long it took.
        var isCut = false
        func hasRested(before next: Int) -> Bool { rests.contains { $0 >= lastId && $0 < next } }

        var index = start
        while index < rows.count, !isCut {
            let row = rows[index]
            if index > start {
                guard onward, row.id <= end else { break }
                switch row {
                case .line(_, let messages):
                    isCut = isAnswered && hasRested(before: messages.first?.id ?? row.id)
                case .message(let message):
                    let rested = hasRested(before: message.id)
                    isCut = Self.opensTurn(message) ? isAnswered || rested : isAnswered && rested
                }
                if isCut { break }
            }
            switch row {
            case .line(let lineId, let messages):
                if isAnswered, messages.contains(where: Conversation.isWork) { isAnswered = false }
                lineIds.append(lineId)
                entries.reserveCapacity(entries.count + messages.count)
                for message in messages {
                    lastId = max(lastId, message.id)
                    // Its length is said at the end, below the answer it came after.
                    if Self.isLength(message) { self.length = message } else { entries.append(.step(message)) }
                }
            case .message(let message):
                if Conversation.isTalk(message) { isAnswered = message.type == .assistant }
                lastId = max(lastId, message.id)
                if message.type == .assistant {
                    // The rare reply that also calls a tool: its steps are steps, its words are words.
                    if message.thinking?.isEmpty == false || message.toolCalls?.isEmpty == false {
                        entries.append(.step(message.withoutContent))
                    }
                    entries.append(.wrote(message))
                } else if message.type == .user, message.subtype == nil {
                    entries.append(.wrote(message))
                } else {
                    entries.append(.step(message))
                }
                isCut = message.subtype == "interrupt"
            }
            index += 1
        }
        // The turn's length is these steps' own unless something that is not part of them stands before it.
        if let length, !isCut, !(index < rows.count && rows[index].id < length.id) { self.length = length }
        isEnded = onward && (isCut || length != nil || (isAnswered && hasRested(before: .max)))
    }

    /// A message the conversation draws nowhere (a check that passed, a length on its own), by itself.
    public init(alone message: Message) {
        entries = [.step(message)]
        isEnded = true
    }

    /// The reply that the work of line `lineId` led to, past what was sent into the turn; `nil` where
    /// none came of it.
    public static func answer(after lineId: Int, in rows: [ConversationRow], rests: [Int]) -> Message? {
        guard let at = rows.firstIndex(where: { $0.id == lineId }) else { return nil }
        var before = lineId
        for row in rows[(at + 1)...] {
            switch row {
            case .line(let id, let messages): before = messages.last?.id ?? id
            case .message(let message):
                if message.type == .assistant { return message }
                let rested = rests.contains { $0 >= before && $0 < message.id }
                if !opensTurn(message) || rested { return nil }
                before = message.id
            }
        }
        return nil
    }

    /// The newest line, when steps opened on it now would go on with what follows; `nil` when none would.
    public static func runningLine(in rows: [ConversationRow], loaded: [Message], rests: [Int]) -> Int? {
        for row in rows.reversed() {
            switch row {
            case .line(let id, _):
                let steps = StepsContent(of: rows, holding: id, onward: true, loaded: loaded, rests: rests)
                return steps?.isEnded == false ? id : nil
            case .message(let message):
                if opensTurn(message) { return nil }
            }
        }
        return nil
    }

    /// How the turn ended, as the last line of its steps; `nil` while it has not, or was cut short.
    public func ending(onward: Bool, summary: WorkSummary) -> String? {
        if case .step(let last)? = entries.last, last.subtype == "interrupt" { return nil }
        if let time = summary.answeredAfter { return time.prefix(1).uppercased() + time.dropFirst() }
        if onward, isEnded, case .wrote? = entries.last { return "Answered" }
        return nil
    }

    /// What starts a turn of its own: something somebody said or sent, or a prompt a schedule wrote.
    private static func opensTurn(_ message: Message) -> Bool {
        message.type == .user && Conversation.isTalk(message)
            && !["agent_message", "compact_summary", "interrupt"].contains(message.subtype)
    }

    private static func isLength(_ message: Message) -> Bool {
        message.type == .system && message.subtype == "duration"
    }

    /// The first length after the message `id`. Ids rise, so what comes before is not looked at.
    private static func length(after id: Int, in loaded: [Message]) -> Message? {
        var low = 0
        var high = loaded.count
        while low < high {
            let middle = (low + high) / 2
            if loaded[middle].id <= id { low = middle + 1 } else { high = middle }
        }
        return loaded[low...].first(where: isLength)
    }
}

extension ConversationRow {
    /// Whether the row is a line that folds the message.
    fileprivate func folds(_ messageId: Int) -> Bool {
        guard case .line(_, let messages) = self else { return false }
        return messages.contains { $0.id == messageId }
    }
}

extension Message {
    /// The steps of a reply that also says something.
    fileprivate var withoutContent: Message {
        Message(
            id: id, sessionId: sessionId, type: type, subtype: subtype, outboxId: outboxId, timestamp: timestamp,
            content: nil, thinking: thinking, toolCalls: toolCalls, toolResult: toolResult,
            hookSummary: hookSummary, tokens: tokens, origin: origin, originMeta: originMeta,
            notificationMarker: notificationMarker, createdAt: createdAt)
    }
}
