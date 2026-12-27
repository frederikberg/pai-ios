import Foundation
import Observation

/// How long a title may be and where a longer one is cut: the server's rule (pai-cloud
/// `todos/titles.py`) by the same steps. The server does the cutting, at create and at every
/// later title change, and puts the words after the cut on top of the description; the phone sends
/// what was typed and only shows, while typing, which words will move.
public enum TodoTitles {
    /// The longest title a todo keeps, counted as the server counts it (Unicode scalars).
    public static let limit = 500

    /// `text` as the title that stays and the words that move to the description.
    public static func split(_ text: String) -> (title: String, rest: String) {
        let scalars = Array(text.unicodeScalars)
        guard let cut = cutIndex(scalars) else { return (text, "") }
        return (string(scalars[..<cut]).trimmingTrailingWhitespace(), string(scalars[cut...]).trimmed())
    }

    /// Where a title longer than the limit is cut: the last whitespace inside the limit, or the
    /// limit itself inside a first word longer than that. Nil when it fits.
    static func cutIndex(_ scalars: [Unicode.Scalar]) -> Int? {
        guard scalars.count > limit else { return nil }
        if scalars[limit].properties.isWhitespace { return limit }
        guard let space = scalars[..<limit].lastIndex(where: { $0.properties.isWhitespace }), space > 0,
            scalars[..<space].contains(where: { !$0.properties.isWhitespace })
        else { return limit }
        return space
    }

    private static func string(_ scalars: ArraySlice<Unicode.Scalar>) -> String {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        return String(view)
    }

    /// The parts of a typed line that will move to the description, as UTF-16 ranges of the line.
    /// `tokens` are the words the parser reads as fields (a day, a tag): they are no part of the
    /// title, so they neither count towards the limit nor move.
    public static func overflow(of text: String, tokens: [TodoParseToken] = []) -> [Range<Int>] {
        let scalars = Array(text.unicodeScalars)
        guard scalars.count > limit else { return [] }
        var isField = [Bool](repeating: false, count: scalars.count)
        for token in tokens where token.start < token.end {
            for index in max(0, token.start)..<min(scalars.count, token.end) { isField[index] = true }
        }
        let kept = scalars.indices.filter { !isField[$0] }
        guard let cut = cutIndex(kept.map { scalars[$0] }) else { return [] }
        let from = kept[cut]
        var ranges: [Range<Int>] = []
        var offset = 0
        for (index, scalar) in scalars.enumerated() {
            let width = scalar.utf16.count
            if index >= from, !isField[index] {
                if let last = ranges.last, last.upperBound == offset {
                    ranges[ranges.count - 1] = last.lowerBound..<(offset + width)
                } else {
                    ranges.append(offset..<(offset + width))
                }
            }
            offset += width
        }
        return ranges
    }
}

extension String {
    fileprivate func trimmed() -> String { trimmingCharacters(in: .whitespacesAndNewlines) }

    fileprivate func trimmingTrailingWhitespace() -> String {
        var scalars = Array(unicodeScalars)
        while let last = scalars.last, last.properties.isWhitespace { scalars.removeLast() }
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        return String(view)
    }
}

/// What the pickers chose for a todo not made yet, the web's `AddDraft` (`quickadd/draft.ts`): a
/// chosen field replaces what the line typed and what the view would give; "no day" and "no
/// deadline" are choices too. Tags add to the line's and the view's.
public struct TodoAddDraft: Codable, Equatable, Sendable {
    public var when: TodoWhen?
    /// "No day" was chosen: the view's day stays off this todo.
    public var noDay = false
    public var someday: Bool?
    /// The repeat as the JSON the wire carries.
    public var repeatRule: [String: PaiJSONValue]?
    /// "No repeat" was chosen: a repeat the line typed or the view would give stays off this todo.
    public var noRepeat = false
    public var deadline: TodoDeadline?
    public var noDeadline = false
    public var horizon: TodoHorizon?
    public var list: String?
    public var tags: [String] = []
    /// Nudge specs (`{id, at}` or `{id, before}`), as a `todo.create` carries them.
    public var nudges: [PaiJSONValue] = []
    public var desk: Bool?

    public init() {}

    public var isEmpty: Bool { self == TodoAddDraft() }

    /// A repeat chosen, or taken off: "no repeat" is a choice that outranks what the line typed.
    public mutating func setRepeat(_ rule: [String: PaiJSONValue]?) {
        repeatRule = rule
        noRepeat = rule == nil
    }

    /// The day chosen, or taken off. Without a day nothing repeats and no nudge counts from it, so
    /// choosing "No date" also takes those off this todo; a day chosen again leaves them off.
    public mutating func setWhen(_ chosen: TodoWhen?) {
        when = chosen
        // A length goes with its time.
        if when?.time == nil { when?.minutes = nil }
        noDay = chosen == nil
        guard chosen == nil else {
            someday = nil
            return
        }
        setRepeat(nil)
        nudges.removeAll { Self.basis(of: $0) == "when" }
    }

    /// The deadline chosen, or taken off, with the nudges that counted from it.
    public mutating func setDeadline(_ chosen: TodoDeadline?) {
        deadline = chosen
        noDeadline = chosen == nil
        if chosen == nil { nudges.removeAll { Self.basis(of: $0) == "deadline" } }
    }

    /// What a nudge spec counts from: `when` or `deadline`; nil for one at a fixed moment.
    static func basis(of spec: PaiJSONValue) -> String? {
        guard case .object(let fields) = spec, case .object(let before) = fields["before"] else { return nil }
        return before["basis"]?.stringValue
    }

    enum CodingKeys: String, CodingKey {
        case when, someday, deadline, horizon, list, tags, nudges, desk
        case noDay = "no_day"
        case noDeadline = "no_deadline"
        case noRepeat = "no_repeat"
        case repeatRule = "repeat"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        when = try container.decodeIfPresent(TodoWhen.self, forKey: .when)
        noDay = try container.decodeIfPresent(Bool.self, forKey: .noDay) ?? false
        someday = try container.decodeIfPresent(Bool.self, forKey: .someday)
        repeatRule = try container.decodeIfPresent([String: PaiJSONValue].self, forKey: .repeatRule)
        noRepeat = try container.decodeIfPresent(Bool.self, forKey: .noRepeat) ?? false
        deadline = try container.decodeIfPresent(TodoDeadline.self, forKey: .deadline)
        noDeadline = try container.decodeIfPresent(Bool.self, forKey: .noDeadline) ?? false
        horizon = try container.decodeIfPresent(TodoHorizon.self, forKey: .horizon)
        list = try container.decodeIfPresent(String.self, forKey: .list)
        tags = try container.decodeIfPresent([String].self, forKey: .tags) ?? []
        nudges = try container.decodeIfPresent([PaiJSONValue].self, forKey: .nudges) ?? []
        desk = try container.decodeIfPresent(Bool.self, forKey: .desk)
    }
}

extension TodoCreatePlace {
    /// A subtask's place when its parent was opened from a view: under its parent, with that
    /// view's defaults except the list and the parent, which are the parent's own (the web's
    /// `subtaskDefaults`).
    public static func under(parent: String, viewDefaults: TodoViewDefaults?) -> TodoCreatePlace {
        TodoCreatePlace(
            defaults: TodoViewDefaults(
                tags: viewDefaults?.tags, horizon: viewDefaults?.horizon, list: nil, when: viewDefaults?.when,
                desk: viewDefaults?.desk, parent: parent),
            listId: nil)
    }
}

extension TodoCreate {
    /// The `todo.create` a sheet would send right now, for showing what will be saved before it
    /// is: the view's defaults, the line's reading over them, the pickers' choices over both.
    public static func preview(
        title: String, answer: TodosParseAnswer?, place: TodoCreatePlace, dismissed: Set<String>, picks: TodoAddDraft,
        today: String?
    ) -> TodoOp {
        let op = Self.op(
            id: "", title: title, place: place, today: today, typed: answer.map(Self.typed(from:)) ?? [:],
            dismissed: cleared(dismissed, answer: answer))
        return withDraft(op, picks)
    }

    /// The `todo.create` a sheet sends: the line's op (its typed fields over the view's defaults)
    /// with the pickers' choices laid over it, the web's `withDraft`.
    public static func withDraft(_ op: TodoOp, _ draft: TodoAddDraft) -> TodoOp {
        var out = op
        if let when = draft.when {
            out = out.setting("when", when.json)
            out = out.setting("someday", .bool(false))
        } else if draft.noDay {
            out = out.setting("when", .null)
        }
        if draft.when == nil, let someday = draft.someday { out = out.setting("someday", .bool(someday)) }
        if let rule = draft.repeatRule {
            out = out.setting("repeat", .object(rule))
        } else if draft.noRepeat {
            out = out.setting("repeat", .null)
        }
        if let deadline = draft.deadline {
            out = out.setting(
                "deadline",
                .object([
                    "date": .string(deadline.date),
                    "lead_days": deadline.leadDays.map { .number(Decimal($0)) } ?? .null,
                ]))
        } else if draft.noDeadline {
            out = out.setting("deadline", .null)
        }
        if let horizon = draft.horizon { out = out.setting("horizon", .string(horizon.rawValue)) }
        if let list = draft.list { out = out.setting("list", .string(list)) }
        if !draft.tags.isEmpty {
            var tags = out.strings("tags") ?? []
            for tag in draft.tags where !tags.contains(where: { $0.lowercased() == tag.lowercased() }) {
                tags.append(tag)
            }
            out = out.setting("tags", .array(tags.map(PaiJSONValue.string)))
        }
        var nudges: [PaiJSONValue] = []
        if case .array(let typed) = out.fields["nudges"] { nudges = typed }
        nudges += draft.nudges
        // What counts from a day or a deadline that was taken off goes with it.
        if draft.noDay && draft.when == nil { nudges.removeAll { TodoAddDraft.basis(of: $0) == "when" } }
        if draft.noDeadline && draft.deadline == nil { nudges.removeAll { TodoAddDraft.basis(of: $0) == "deadline" } }
        if !nudges.isEmpty || out.fields["nudges"] != nil { out = out.setting("nudges", .array(nudges)) }
        if let desk = draft.desk { out = out.setting("desk", .bool(desk)) }
        return out
    }
}

/// The fields a todo has, or a new one will get: what a picker shows as chosen, whichever of the
/// two it is opened for.
public struct TodoEntryValues: Equatable, Sendable {
    public var when: TodoWhen?
    public var someday = false
    public var repeatRule: [String: PaiJSONValue]?
    public var deadline: TodoDeadline?
    /// Nil on a new todo nobody gave one: the server makes it Whenever.
    public var horizon: TodoHorizon?
    public var listId: String?
    public var tags: [String] = []
    public var nudges: [TodoNudge] = []
    public var onDesk = false

    public init() {}

    /// An existing todo's fields, with the caller's nudges on it.
    public init(todo: Todo, nudges: [TodoNudge]) {
        when = todo.when
        someday = todo.someday
        repeatRule = todo.repeat.map(TodoFieldOps.repeatJSON)
        deadline = todo.deadline
        horizon = todo.horizon
        listId = todo.listId
        tags = todo.tags
        self.nudges = nudges
        onDesk = todo.onDesk
    }

    /// What a `todo.create` will make.
    public init(create op: TodoOp) {
        when = op.decoded("when", as: TodoWhen.self)
        someday = op.bool("someday") ?? false
        if case .object(let rule) = op.fields["repeat"] { repeatRule = rule }
        deadline = op.decoded("deadline", as: TodoDeadline.self)
        horizon = op.string("horizon").map { TodoHorizon.knownValues[$0] ?? .unrecognized($0) }
        listId = op.string("list")
        tags = op.strings("tags") ?? []
        onDesk = op.bool("desk") ?? false
        if case .array(let specs) = op.fields["nudges"] {
            let sets = specs.compactMap { spec -> TodoOp? in
                guard case .object(var fields) = spec else { return nil }
                fields["op"] = .string("nudge.set")
                fields["todo"] = .string(Self.newTodo)
                return TodoOp(fields: fields)
            }
            nudges = TodoWords.overlayNudges([], ops: sets, todoId: Self.newTodo)
        }
    }

    private static let newTodo = "new"
}

extension TodoFieldOps {
    /// A nudge as a new todo carries it: `nudge.set`'s own fields without the op and the todo.
    public static func nudgeSpec(_ choice: NudgeChoice, id: String) -> PaiJSONValue {
        var fields = nudgeSet("", choice, id: id).fields
        fields["op"] = nil
        fields["todo"] = nil
        return .object(fields)
    }
}

extension TodoAddChip {
    /// Every chip of a sheet for a new todo: the view's defaults still standing (dashed, a tap
    /// leaves one off), what the line typed, and what the pickers chose. A picked field replaces the typed and the default chip of its
    /// kind; tags add up.
    public static func all(
        place: TodoCreatePlace, dismissed: Set<String>, answer: TodosParseAnswer?, draft: TodoAddDraft, today: String,
        listName: (String) -> String?
    ) -> [TodoAddChip] {
        let picked = Self.picked(draft, today: today, listName: listName)
        // "No date" is a choice about the day, so it stands in for the day's chip.
        var replaced = Set(picked.map(\.kind).filter { $0 != "tag" && $0 != "nudge" })
        if draft.noRepeat { replaced.insert("repeat") }
        if replaced.contains("clear") { replaced.insert("when") }
        if replaced.contains("when") { replaced.insert("clear") }
        let gone = TodoCreate.cleared(dismissed, answer: answer)
        let defaults = Self.defaults(place.defaults, dismissed: gone, typed: answer, listName: listName)
            .filter { !replaced.contains($0.kind) }
        let leftWithDay = Set(
            (answer?.fields.nudges ?? []).compactMap { spec -> String? in
                let basis = TodoAddDraft.basis(of: spec)
                let gone = (basis == "when" && draft.noDay) || (basis == "deadline" && draft.noDeadline)
                guard gone, case .object(let fields) = spec else { return nil }
                return fields["id"]?.stringValue.map { "nudge:\($0)" }
            })
        let typed = Self.read(answer, today: today).filter {
            !replaced.contains($0.kind) && !leftWithDay.contains($0.key)
        }
        return defaults + typed + picked
    }

    /// The chips of what the pickers chose.
    public static func picked(_ draft: TodoAddDraft, today: String, listName: (String) -> String?) -> [TodoAddChip] {
        var chips: [TodoAddChip] = []
        if let when = draft.when {
            let label = TodoDates.label(when, today: today)
            chips.append(TodoAddChip(key: "pick:when", kind: "when", label: label))
        } else if draft.noDay {
            chips.append(TodoAddChip(key: "pick:when", kind: "clear", label: "No date"))
        } else if draft.someday == true {
            chips.append(TodoAddChip(key: "pick:when", kind: "when", label: "Someday"))
        }
        if let deadline = draft.deadline {
            chips.append(
                TodoAddChip(
                    key: "pick:deadline", kind: "deadline",
                    label: "Deadline \(TodoDates.relativeDay(deadline.date, today: today))"))
        }
        if let rule = draft.repeatRule {
            chips.append(
                TodoAddChip(key: "pick:repeat", kind: "repeat", label: TodoWords.repeatRule(rule)))
        }
        if let horizon = draft.horizon {
            let mark = TodoHorizonMark.of(horizon)
            chips.append(
                TodoAddChip(
                    key: "pick:horizon", kind: "horizon", label: mark.label, color: mark.color)
            )
        }
        for tag in draft.tags {
            chips.append(TodoAddChip(key: "pick:tag:\(tag)", kind: "tag", label: tag))
        }
        if let list = draft.list {
            chips.append(TodoAddChip(key: "pick:list", kind: "list", label: listName(list) ?? "List"))
        }
        if draft.desk == true {
            chips.append(TodoAddChip(key: "pick:desk", kind: "desk", label: "Desk"))
        }
        for nudge in TodoEntryValues(create: TodoOp(fields: ["nudges": .array(draft.nudges)])).nudges {
            chips.append(
                TodoAddChip(
                    key: "pick:nudge:\(nudge.id)", kind: "nudge", label: TodoWords.nudgeShort(nudge)))
        }
        return chips
    }

    /// The chips that say what an existing todo's fields hold, in the block on top of its screen.
    public static func fields(_ values: TodoEntryValues, today: String, listName: String?) -> [TodoAddChip] {
        var chips: [TodoAddChip] = []
        if let when = values.when {
            let label = TodoDates.label(when, today: today)
            chips.append(TodoAddChip(key: "when", kind: "when", label: label))
        } else if values.someday {
            chips.append(TodoAddChip(key: "when", kind: "when", label: "Someday"))
        }
        if let deadline = values.deadline {
            chips.append(
                TodoAddChip(
                    key: "deadline", kind: "deadline",
                    label: "Deadline \(TodoDates.relativeDay(deadline.date, today: today))"))
        }
        if let rule = values.repeatRule {
            var shown = rule
            shown["until"] = nil
            chips.append(TodoAddChip(key: "repeat", kind: "repeat", label: TodoWords.repeatRule(shown)))
        }
        if let horizon = values.horizon {
            let mark = TodoHorizonMark.of(horizon)
            chips.append(TodoAddChip(key: "horizon", kind: "horizon", label: mark.label, color: mark.color))
        }
        for tag in values.tags { chips.append(TodoAddChip(key: "tag:\(tag)", kind: "tag", label: tag)) }
        if !values.nudges.isEmpty {
            chips.append(TodoAddChip(key: "nudges", kind: "nudge", label: String(values.nudges.count)))
        }
        if let listName { chips.append(TodoAddChip(key: "list", kind: "list", label: listName)) }
        if values.onDesk { chips.append(TodoAddChip(key: "desk", kind: "desk", label: "Desk")) }
        return chips
    }

    /// The block field a chip kind stands for; nil for a chip that is no field of the block (a
    /// parsed parent, say). Repeat, nudges and a cleared day are all edited in the When panel,
    /// so they stand for `.when`.
    public static func blockField(chipKind: String) -> TodoBlockField? {
        switch chipKind {
        case "when", "repeat", "nudge", "clear": .when
        case "horizon": .horizon
        case "tag": .tags
        case "deadline": .deadline
        case "list": .list
        case "desk": .desk
        default: nil
        }
    }

    /// The chips of a todo's own block: what `fields` returns, without the chip a Whenever
    /// horizon stands for. Whenever is the absence of a horizon, not a value, so the block shows
    /// no label for it and the rail keeps its button.
    public static func blockChips(
        _ values: TodoEntryValues, today: String, listName: String?
    ) -> [TodoAddChip] {
        fields(values, today: today, listName: listName).filter { chip in
            chip.kind != "horizon" || values.horizon != .whenever
        }
    }

    /// The fields of a todo's block that hold a value, read off the very chips the block shows
    /// (`blockChips`): one source for the chip row and the rail, so a field is never in both rows
    /// or in neither. A nudge's bell opens the When panel but stands for no day, repeat or
    /// length, so it hides no rail button.
    public static func setBlockFields(
        _ values: TodoEntryValues, today: String, listName: String?
    ) -> Set<TodoBlockField> {
        Set(
            blockChips(values, today: today, listName: listName).compactMap { chip in
                chip.kind == "nudge" ? nil : blockField(chipKind: chip.kind)
            })
    }
}

/// A field of a todo's block that a chip can stand for. The block says each fact once: a set
/// field shows as its chip, an empty one as a rail button, and the two rows read this one list.
public enum TodoBlockField: String, CaseIterable, Sendable {
    case when, horizon, tags, deadline, list, desk
}

/// What a sheet for a new todo holds while it is open: the line, the description, what the
/// pickers chose and the view's defaults left off.
public struct TodoEntryDraft: Codable, Equatable, Sendable {
    public var text = ""
    public var description = ""
    public var picks = TodoAddDraft()
    public var dismissed: [String] = []

    public init() {}

    /// Nothing typed and nothing chosen: there is nothing to keep.
    public var isEmpty: Bool { !holdsWords && picks.isEmpty && dismissed.isEmpty }

    /// Words were typed, into the line or the description: closing the sheet asks first.
    public var holdsWords: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// The drafts of the sheets for a new todo, kept on the device while they hold anything, so an
/// app that is killed, a crash or an outage never takes half-typed words with it (the web's
/// `quickadd/lineDraft.ts`). One entry per sheet: the page's add sheet, and one per parent for its
/// subtask sheet. An entry goes once its todo is sent or the person discards it.
@MainActor
public final class TodoEntryDrafts {
    private let storage: (any SettingsKeyValueStore)?
    private var held: [String: TodoEntryDraft] = [:]

    /// The add sheet's entry, whichever page opened it.
    public static let pageKey = "page"

    public static func subtaskKey(parent: String) -> String { "sub:\(parent)" }

    static func storageKey(_ key: String) -> String { "todos.entryDraft.\(key)" }

    /// `storage` nil keeps nothing between launches (tests, fixture runs).
    public init(storage: (any SettingsKeyValueStore)?) {
        self.storage = storage
    }

    public func draft(for key: String) -> TodoEntryDraft {
        if let draft = held[key] { return draft }
        let stored: TodoEntryDraft? = storage?.value(forKey: Self.storageKey(key))
        return stored ?? TodoEntryDraft()
    }

    /// Keeps the draft; an empty one removes the entry.
    public func keep(_ draft: TodoEntryDraft, for key: String) {
        guard !draft.isEmpty else {
            discard(key)
            return
        }
        held[key] = draft
        storage?.setValue(draft, forKey: Self.storageKey(key))
    }

    public func discard(_ key: String) {
        held[key] = nil
        storage?.setData(nil, forKey: Self.storageKey(key))
    }
}

/// Where "Add here" under a section of the desk puts a new todo.
public enum TodoDeskSections {
    /// The desk split at its dividers: the cards before the first one (`divider` nil), then each
    /// divider with the cards under it.
    public static func sections(_ desk: [TodoDeskItem]) -> [(divider: TodoDeskItem?, cards: [TodoDeskItem])] {
        var out: [(divider: TodoDeskItem?, cards: [TodoDeskItem])] = [(nil, [])]
        for item in desk {
            if item.kind == .divider {
                out.append((item, []))
            } else {
                out[out.count - 1].cards.append(item)
            }
        }
        return out
    }

    /// The end of a section: after its last card, after the divider itself when it has none, and
    /// first on the desk for an empty top.
    public static func end(of dividerId: String?, in desk: [TodoDeskItem]) -> TodoPosition {
        guard let section = sections(desk).first(where: { $0.divider?.id == dividerId }) else { return .last }
        if let last = section.cards.last { return .after(TodoDeskArrange.ref(last)) }
        if let divider = section.divider { return .after(divider.id) }
        return .first
    }
}

/// A file on its way to a todo: the hash its bytes are stored under and the name it keeps.
public enum TodoBlobs {
    public static func sha256Hex(_ data: Data) -> String {
        Sha256.digest(Array(data)).map { String(format: "%02x", $0) }.joined()
    }

    /// A name the server takes: one line, at most 255 characters, never empty.
    static func name(_ name: String) -> String {
        let line = name.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return line.isEmpty ? "file" : String(line.prefix(255))
    }
}

extension TodosErrorBody {
    /// A refusal the phone itself states, in the server's shape.
    static func plain(_ error: String, _ message: String) -> TodosErrorBody {
        TodosErrorBody(
            error: error, message: message, field: nil, listId: nil, needs: nil, ref: nil, todo: nil, current: nil,
            since: nil, index: nil, op: nil, reason: nil, fields: nil)
    }
}

/// A description being written: saved by itself a moment after typing stops and on leaving, one
/// save after the other, each guarded by the hash the save before it was answered with, so the
/// person's own earlier save is never mistaken for someone else's change.
@Observable
@MainActor
public final class TodoBodySaver {
    public enum Status: Equatable, Sendable {
        case saved, unsaved, saving
        /// Kept on the phone; it goes out once there is a connection.
        case waiting
        /// The server refused the save; the words stay in the editor.
        case refused(String)
    }

    public let todoId: String
    public var text: String { didSet { if text != oldValue, text != savedText { state = .unsaved } } }
    public private(set) var state = Status.saved

    @ObservationIgnored private var savedText: String
    @ObservationIgnored private var hash: String
    @ObservationIgnored private var running = false
    @ObservationIgnored private var queued: String?
    @ObservationIgnored private let store: TodosStore
    /// The todo is encrypted: every save goes out sealed with the key.
    @ObservationIgnored private let sealed: Bool

    /// How long typing pauses before the description saves itself.
    public static let pauseSeconds: TimeInterval = 1.2

    /// Nil while the todo's whole description has not been read (a row carries only its first
    /// line), and for an encrypted todo whose words do not open here.
    public init?(_ todo: Todo, store: TodosStore) {
        guard let body = todo.body, !todo.isLocked else { return nil }
        todoId = todo.id
        sealed = todo.isEncrypted
        text = body
        savedText = body
        hash = todo.bodyHash
        self.store = store
    }

    /// Saves what is typed, and again whatever was typed while that save was on its way.
    /// `overwriting` drops the guard, for the person who chose their words over a change made
    /// elsewhere.
    public func save(overwriting: Bool = false) async {
        guard !running else { return }
        running = true
        defer { running = false }
        while text != savedText {
            let sending = text
            if let queued {
                // Still on the phone: the newer words replace it, guarded as it was.
                store.withdraw(changeId: queued)
                self.queued = nil
            }
            let guardHash = overwriting ? nil : hash
            let op: TodoOp
            if sealed {
                guard let key = store.key else {
                    state = .refused("The encryption key is no longer on this \(ThisDevice.name).")
                    return
                }
                op = TodoSealedOps.body(todoId, sending, ifBodyHash: guardHash, key: key)
            } else {
                op = TodoFieldOps.body(todoId, sending, ifBodyHash: guardHash)
            }
            state = .saving
            let changeId = store.submit([op])
            switch await store.settled(changeId, timeout: 30) {
            case .applied(let result):
                savedText = sending
                if let answered = result?.todos.first(where: { $0.id == todoId })?.bodyHash { hash = answered }
                state = text == savedText ? .saved : .unsaved
            case .waiting:
                queued = changeId
                state = .waiting
                return
            case .refused(let refusal):
                state = .refused(refusal.message)
                return
            }
        }
    }
}
