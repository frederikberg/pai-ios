import Foundation

/// A message the page posted to its host.
public enum ReportPageMessage: Equatable, Sendable {
    /// The page's script runs and listens for `init`.
    case ready
    /// How far the reader has scrolled, in the page's own pixels, and the furthest share (0 to 1) of
    /// the page's height the bottom of the screen has reached; `nil` from a page that sends none.
    case position(Double, progress: Double?)
    /// A tap on an answer of a decision, or Do it / Other on a could-act item (`answer` the note,
    /// `do it` when none): its line goes into the session's draft. `nil` takes it back.
    case pick(key: String, answer: String?)
    /// A thumb on a votable topic: -1, 1, or 0 to clear it.
    case vote(key: String, value: Int)
    /// Todo, Not for me, or back to open, on a could-act item.
    case act(key: String, action: ReportItemAction, note: String?)
    /// The fingerprints of the page's blocks in reading order, for the change marks.
    case blocks([String])
}

/// What a could-act item's `act` asks for.
public enum ReportItemAction: String, Sendable, Equatable {
    case todo, dismiss, reopen
}

/// One item's state as the page draws it (`ItemState` of the protocol).
public struct ReportItemState: Equatable, Sendable, Encodable {
    public let kind: String
    /// `open`, `drafted` (a line of the draft answers it), `sent`, `answered`, `withdrawn`,
    /// `moved`, `todo`, `dismissed` or `closed`.
    public let state: String
    /// `D7` for a decision.
    public let label: String?
    /// A decision's answer once answered.
    public let answer: String?
    /// The text of the drafted line, or what was sent.
    public let pick: String?
    public let vote: Int
    /// When it was answered, sent or made a todo.
    public let at: String?
    /// The title of the session a moved card went to.
    public let movedTo: String?

    public init(
        kind: String, state: String, label: String? = nil, answer: String? = nil, pick: String? = nil, vote: Int = 0,
        at: String? = nil, movedTo: String? = nil
    ) {
        self.kind = kind
        self.state = state
        self.label = label
        self.answer = answer
        self.pick = pick
        self.vote = vote
        self.at = at
        self.movedTo = movedTo
    }

    enum CodingKeys: String, CodingKey {
        case kind, state, label, answer, pick, vote, at
        case movedTo = "moved_to"
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind, forKey: .kind)
        try container.encode(state, forKey: .state)
        try container.encode(label, forKey: .label)
        try container.encode(answer, forKey: .answer)
        try container.encode(pick, forKey: .pick)
        try container.encode(vote, forKey: .vote)
        try container.encodeIfPresent(at, forKey: .at)
        try container.encodeIfPresent(movedTo, forKey: .movedTo)
    }
}

/// The postMessage protocol between a report's page and the app, as
/// `docs/architecture/dynamic-reports.md` in pai-cloud defines it and
/// `web/src/apps/reports/reportProtocol.ts` implements it. This file is its Swift twin.
///
/// Every message is a JSON object `{protocol: "pai-report", version: 1, type, ...}`. The page is
/// never trusted, so anything that is not a well-formed message of this protocol is `nil`, and
/// nothing a page says sends a message or answers a decision: a pick only writes a line into the
/// draft the reader sends himself.
public enum ReportProtocol {
    public static let name = "pai-report"
    public static let version = 1

    /// The longest answer a page may hand over.
    public static let answerMaxCharacters = 4000
    /// The most block fingerprints a page may report, and the longest one.
    public static let blocksMax = 2000
    public static let blockMaxCharacters = 16

    /// The `type` of every message a page may post. A host hands exactly these to ``parse(json:)``:
    /// a type missing here never arrives, whatever the page sends.
    public enum PageMessageType: String, CaseIterable, Sendable {
        case ready, position, pick, vote, act, blocks
    }

    /// A message the page posted, or `nil` when it is not a well-formed one of this protocol.
    public static func parse(json: String) -> ReportPageMessage? {
        guard let data = json.data(using: .utf8),
            case .object(let object)? = try? JSONDecoder().decode(PaiJSONValue.self, from: data),
            case .string(name)? = object["protocol"], case .number(let number)? = object["version"],
            number == Decimal(version), case .string(let rawType)? = object["type"],
            let type = PageMessageType(rawValue: rawType)
        else { return nil }
        switch type {
        case .ready:
            return .ready
        case .position:
            guard case .number(let y)? = object["y"], y >= 0 else { return nil }
            var progress: Double?
            if case .number(let share)? = object["progress"], share >= 0, share <= 1 {
                progress = NSDecimalNumber(decimal: share).doubleValue
            }
            return .position(NSDecimalNumber(decimal: y).doubleValue, progress: progress)
        case .pick:
            guard let key = itemKey(object["key"]) else { return nil }
            switch object["answer"] {
            case .null?, nil:
                return .pick(key: key, answer: nil)
            case .string(let answer)?:
                let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, answer.count <= answerMaxCharacters else { return nil }
                return .pick(key: key, answer: answer)
            default:
                return nil
            }
        case .vote:
            guard let key = itemKey(object["key"]), case .number(let value)? = object["value"],
                [-1, 0, 1].contains(value)
            else { return nil }
            return .vote(key: key, value: NSDecimalNumber(decimal: value).intValue)
        case .act:
            guard let key = itemKey(object["key"]), case .string(let raw)? = object["action"],
                let action = ReportItemAction(rawValue: raw)
            else { return nil }
            var note: String?
            if case .string(let text)? = object["note"], text.count <= answerMaxCharacters { note = text }
            return .act(key: key, action: action, note: note)
        case .blocks:
            guard case .array(let values)? = object["blocks"], values.count <= blocksMax else { return nil }
            var blocks: [String] = []
            for value in values {
                guard case .string(let block) = value, block.count <= blockMaxCharacters else { return nil }
                blocks.append(block)
            }
            return .blocks(blocks)
        }
    }

    private static func itemKey(_ value: PaiJSONValue?) -> String? {
        guard case .string(let key)? = value, !key.isEmpty, key.count <= 120 else { return nil }
        return key
    }

    /// What the host offers this reader: Todo on a could-act item, and a message to send the
    /// lines with.
    public struct Can: Equatable, Sendable, Encodable {
        public let todo: Bool
        public let send: Bool

        public init(todo: Bool, send: Bool) {
            self.todo = todo
            self.send = send
        }
    }

    /// The `init` message the host answers each `ready` with: the state of every item, what this
    /// reader can do, the block fingerprints of the last read when the report changed since, and
    /// the reading position to return to.
    public static func initMessage(
        items: [String: ReportItemState], can: Can, seen: [String]?, position: Double?
    ) -> String {
        struct Message: Encodable {
            let items: [String: ReportItemState]
            let can: Can
            let seen: [String]?
            let position: Double?

            enum CodingKeys: String, CodingKey {
                case protocolName = "protocol"
                case version, type, items, can, seen, position
            }

            func encode(to encoder: Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encode(ReportProtocol.name, forKey: .protocolName)
                try container.encode(ReportProtocol.version, forKey: .version)
                try container.encode("init", forKey: .type)
                try container.encode(items, forKey: .items)
                try container.encode(can, forKey: .can)
                try container.encode(seen, forKey: .seen)
                try container.encode(position, forKey: .position)
            }
        }
        return encode(Message(items: items, can: can, seen: seen, position: position))
    }

    /// The `init` a page published before the report kit gets: its stored answers, shown
    /// read-only, with no session and no composer, so it offers nothing to send.
    public static func readOnlyInitMessage(answers: [String: PaiJSONValue], position: Double?) -> String {
        struct Message: Encodable {
            let answers: [String: PaiJSONValue]
            let position: Double?

            enum CodingKeys: String, CodingKey {
                case protocolName = "protocol"
                case version, type, answers, session, position, composer
            }

            func encode(to encoder: Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encode(ReportProtocol.name, forKey: .protocolName)
                try container.encode(ReportProtocol.version, forKey: .version)
                try container.encode("init", forKey: .type)
                try container.encode(answers, forKey: .answers)
                try container.encodeNil(forKey: .session)
                try container.encode(position, forKey: .position)
                try container.encode(false, forKey: .composer)
            }
        }
        return encode(Message(answers: answers, position: position))
    }

    /// The `failed` message: a tap on `key` the host could not carry out, and why.
    public static func failedMessage(key: String, text: String) -> String {
        struct Message: Encodable {
            let key: String
            let text: String
            enum CodingKeys: String, CodingKey {
                case protocolName = "protocol"
                case version, type, key, text
            }
            func encode(to encoder: Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encode(ReportProtocol.name, forKey: .protocolName)
                try container.encode(ReportProtocol.version, forKey: .version)
                try container.encode("failed", forKey: .type)
                try container.encode(key, forKey: .key)
                try container.encode(text, forKey: .text)
            }
        }
        return encode(Message(key: key, text: text))
    }

    /// The `items` message: item states the page merges over what it holds. Sent in answer to
    /// every `pick`, `vote` and `act` (naming that key) and after any other change.
    public static func itemsMessage(_ items: [String: ReportItemState]) -> String {
        struct Message: Encodable {
            let items: [String: ReportItemState]
            enum CodingKeys: String, CodingKey {
                case protocolName = "protocol"
                case version, type, items
            }
            func encode(to encoder: Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encode(ReportProtocol.name, forKey: .protocolName)
                try container.encode(ReportProtocol.version, forKey: .version)
                try container.encode("items", forKey: .type)
                try container.encode(items, forKey: .items)
            }
        }
        return encode(Message(items: items))
    }

    private static func encode(_ value: some Encodable) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = (try? encoder.encode(value)) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }
}
