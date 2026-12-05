import Foundation

/// A message the page posted to its host.
public enum ReportPageMessage: Equatable, Sendable {
    /// The page's script runs and listens for `init`.
    case ready
    /// How far the reader has scrolled, in the page's own pixels, and the furthest share (0 to 1) of
    /// the page's height the bottom of the screen has reached; `nil` from a page that sends none.
    case position(Double, progress: Double?)
    /// An answer chosen on an open item (an option, Do it, or the text under Other), stored on
    /// the item as its pick. `nil` clears it.
    case pick(key: String, answer: String?)
    /// A thumb on a votable topic: -1, 1, or 0 to clear it.
    case vote(key: String, value: Int)
    /// Todo, Dismiss, or Reopen, on a decision or a suggestion. `note` is the text in the item's
    /// open Other field on a Todo.
    case act(key: String, action: ReportItemAction, note: String?)
    /// The fingerprints of the page's blocks in reading order, for the change marks.
    case blocks([String])
    /// An arrow key pressed while the page had focus: Left is `prev`, Right is `next`.
    case nav(ReportNavDirection)
}

/// Which way a page's `nav` asks to go: `prev` is the newer report, `next` the older one.
public enum ReportNavDirection: String, Sendable, Equatable {
    case prev, next
}

/// What an item's `act` asks for.
public enum ReportItemAction: String, Sendable, Equatable {
    case todo, dismiss, reopen
}

/// One item's state as the page draws it (`ItemState` of the protocol).
public struct ReportItemState: Equatable, Sendable, Encodable {
    /// `decision`, `act` (a suggestion) or `topic`.
    public let kind: String
    /// `open`, `answered`, `dismissed`, `todo`, `withdrawn`, `expired` or `moved`.
    public let state: String
    /// `D7` or `S7`; `nil` while the item has no owner to number it.
    public let label: String?
    /// The answer once answered.
    public let answer: String?
    /// The stored pick of an open item.
    public let pick: String?
    public let vote: Int
    /// Whether the owner's draft holds the item's line.
    public let inMessage: Bool
    /// When it was answered or closed.
    public let at: String?
    /// The title of the session a moved item went to.
    public let movedTo: String?

    public init(
        kind: String, state: String, label: String? = nil, answer: String? = nil, pick: String? = nil, vote: Int = 0,
        inMessage: Bool = false, at: String? = nil, movedTo: String? = nil
    ) {
        self.kind = kind
        self.state = state
        self.label = label
        self.answer = answer
        self.pick = pick
        self.vote = vote
        self.inMessage = inMessage
        self.at = at
        self.movedTo = movedTo
    }

    enum CodingKeys: String, CodingKey {
        case kind, state, label, answer, pick, vote, at
        case inMessage = "in_message"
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
        try container.encode(inMessage, forKey: .inMessage)
        try container.encodeIfPresent(at, forKey: .at)
        try container.encodeIfPresent(movedTo, forKey: .movedTo)
    }
}

/// The postMessage protocol between a report's page and the app, as
/// `docs/architecture/dynamic-reports.md` in pai-cloud defines it and
/// `web/src/apps/reports/reportProtocol.ts` implements it. This file is its Swift twin.
///
/// Every message is a JSON object `{protocol: "pai-report", version: 2, type, ...}`. The page is
/// never trusted, so anything that is not a well-formed message of this protocol is `nil`, and
/// nothing a page says sends a message: a pick is stored on the item, and only the reader's own
/// send carries it to a session.
public enum ReportProtocol {
    public static let name = "pai-report"
    public static let version = 2

    /// The longest answer a page may hand over.
    public static let answerMaxCharacters = 4000
    /// The most block fingerprints a page may report, and the longest one.
    public static let blocksMax = 2000
    public static let blockMaxCharacters = 16

    /// The `type` of every message a page may post; any other is not parsed.
    public enum PageMessageType: String, CaseIterable, Sendable {
        case ready, position, pick, vote, act, blocks, nav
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
        case .nav:
            guard case .string(let raw)? = object["direction"], let direction = ReportNavDirection(rawValue: raw)
            else { return nil }
            return .nav(direction)
        }
    }

    private static func itemKey(_ value: PaiJSONValue?) -> String? {
        guard case .string(let key)? = value, !key.isEmpty, key.count <= 120 else { return nil }
        return key
    }

    /// The `init` message the host answers each `ready` with: the state of every item, the block
    /// fingerprints of the last read when the report changed since, and the reading position to
    /// return to.
    public static func initMessage(items: [String: ReportItemState], seen: [String]?, position: Double?) -> String {
        struct Message: Encodable {
            let items: [String: ReportItemState]
            let seen: [String]?
            let position: Double?

            enum CodingKeys: String, CodingKey {
                case protocolName = "protocol"
                case version, type, items, seen, position
            }

            func encode(to encoder: Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encode(ReportProtocol.name, forKey: .protocolName)
                try container.encode(ReportProtocol.version, forKey: .version)
                try container.encode("init", forKey: .type)
                try container.encode(items, forKey: .items)
                try container.encode(seen, forKey: .seen)
                try container.encode(position, forKey: .position)
            }
        }
        return encode(Message(items: items, seen: seen, position: position))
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
