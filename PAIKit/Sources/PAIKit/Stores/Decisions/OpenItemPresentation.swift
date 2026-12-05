import Foundation

// What the open-items surfaces (the card, the pin, the Open items tab, the report bar, the New
// Session line) derive from the items and a draft. Pure, so every surface says the same thing.

/// Where an item's pick stands against the owner's message draft.
public enum OpenItemDraftState: Equatable, Sendable {
    /// No pick, or a pick no line carries.
    case none
    /// The draft holds the item's line, and it says the pick.
    case inMessage
    /// The draft holds a line for the item that says something else than the pick now does.
    case changed(line: String)

    public static func of(_ item: OpenItem, draft: String) -> OpenItemDraftState {
        guard item.state == .open, let label = item.label, let line = AnswerLines.itemAnswers(in: draft)[label] else {
            return .none
        }
        guard let pick = item.pick, AnswerLines.oneLine(pick) == line else { return .changed(line: line) }
        return .inMessage
    }
}

/// The one button that writes picks into a composer: its words and whether it acts. It never
/// appears or disappears, so nothing around it jumps.
public struct AddToMessage: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        /// Nothing is picked, or no composer is live to write into.
        case disabled
        /// This many picked items have no line yet.
        case add(Int)
        /// A pick changed after its line was written.
        case update
        /// Every pick is in the message as it stands.
        case inMessage
    }

    public let phase: Phase

    public var label: String {
        switch phase {
        case .disabled: "Add to message"
        case .add(let count): "Add \(count) to message"
        case .update: "Update message"
        case .inMessage: "In your message ✓"
        }
    }

    public var isEnabled: Bool {
        switch phase {
        case .add, .update: true
        case .disabled, .inMessage: false
        }
    }

    /// The items of one scope (a report, a session's pin) whose pick Add to message would write.
    public static func picked(_ items: [OpenItem]) -> [OpenItem] {
        items.filter { item in
            guard item.state == .open, item.label != nil, let pick = item.pick else { return false }
            return !AnswerLines.oneLine(pick).isEmpty
        }
    }

    public static func of(_ items: [OpenItem], draft: String, canWrite: Bool) -> AddToMessage {
        let picked = picked(items)
        guard canWrite, !picked.isEmpty else { return AddToMessage(phase: .disabled) }
        let states = picked.map { OpenItemDraftState.of($0, draft: draft) }
        let missing = states.filter { $0 == .none }.count
        if missing > 0 { return AddToMessage(phase: .add(missing)) }
        if states.contains(where: { $0 != .inMessage }) { return AddToMessage(phase: .update) }
        return AddToMessage(phase: .inMessage)
    }

    /// The draft with every pick as its line: a line that stands is rewritten where it stands (a
    /// hand edit is overwritten), a new one goes at the end, text typed between lines stays.
    public static func apply(_ items: [OpenItem], to draft: String) -> String {
        var text = draft
        for item in picked(items) {
            guard let label = item.label else { continue }
            text = AnswerLines.settingItem(label, answer: item.pick, in: text)
        }
        return text
    }
}

/// The counts the folded pin and the tab show.
public struct OpenItemSummary: Equatable, Sendable {
    public let decisions: Int
    public let suggestions: Int
    public let picked: Int
    public let blocking: Int

    public init(_ items: [OpenItem]) {
        let open = items.filter { $0.state == .open }
        decisions = open.filter { $0.kind == .decision }.count
        suggestions = open.filter { $0.kind == .act }.count
        picked = open.filter { $0.pick != nil }.count
        blocking = open.filter(\.blocks).count
    }

    public var open: Int { decisions + suggestions }

    /// "12 open · 3 decisions · 9 suggestions · 2 picked · 1 blocks"; a zero part is left out.
    public var headline: String {
        var parts = ["\(open) open"]
        if decisions > 0 { parts.append(decisions == 1 ? "1 decision" : "\(decisions) decisions") }
        if suggestions > 0 { parts.append(suggestions == 1 ? "1 suggestion" : "\(suggestions) suggestions") }
        if picked > 0 { parts.append("\(picked) picked") }
        if blocking > 0 { parts.append("\(blocking) blocks") }
        return parts.joined(separator: " · ")
    }
}

/// The filter row of an open pin.
public enum OpenItemPinFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "All"
    case decisions = "Decisions"
    case suggestions = "Suggestions"
    case picked = "Picked"

    public var id: String { rawValue }

    public func matches(_ item: OpenItem) -> Bool {
        switch self {
        case .all: true
        case .decisions: item.kind == .decision
        case .suggestions: item.kind == .act
        case .picked: item.pick != nil
        }
    }

    /// The filter row shows above this many items.
    public static let rowThreshold = 10
}

/// One row of an open pin: a report's sub-head or an item.
public enum OpenItemPinRow: Equatable, Identifiable, Sendable {
    case reportHead(OpenItemReport)
    case item(OpenItem)

    public var id: String {
        switch self {
        case .reportHead(let report): "report:\(report.id)"
        case .item(let item): item.id
        }
    }

    /// Free items first, then one sub-head per report with its items, each in the order given.
    /// `keeping` is an item that stays while closed here, so its Undo stays where it was tapped.
    public static func rows(for items: [OpenItem], filter: OpenItemPinFilter = .all, keeping: String? = nil)
        -> [OpenItemPinRow]
    {
        let shown = items.filter { ($0.state == .open || $0.id == keeping) && filter.matches($0) }
        var rows = shown.filter { $0.report == nil }.map(OpenItemPinRow.item)
        var order: [String] = []
        var byReport: [String: [OpenItem]] = [:]
        var reports: [String: OpenItemReport] = [:]
        for item in shown {
            guard let report = item.report else { continue }
            if byReport[report.id] == nil { order.append(report.id) }
            byReport[report.id, default: []].append(item)
            reports[report.id] = report
        }
        for id in order {
            if let report = reports[id] { rows.append(.reportHead(report)) }
            rows += (byReport[id] ?? []).map(OpenItemPinRow.item)
        }
        return rows
    }
}

/// The open items of the Open items tab, grouped: a report's items together, a session's free
/// items together, the slot's together.
public struct OpenItemGroup: Equatable, Identifiable, Sendable {
    public enum Kind: Equatable, Sendable {
        case report(OpenItemReport)
        case session(OpenItemOwner)
        case slot
    }

    public let kind: Kind
    public let owner: OpenItemOwner
    public let items: [OpenItem]
    /// The report's date, or the session's last activity.
    public let date: Date?

    public var id: String {
        switch kind {
        case .report(let report): "report:\(report.id)"
        case .session(let owner): "session:\(owner.sessionId ?? "")"
        case .slot: "slot"
        }
    }

    /// The group head's title.
    public var title: String {
        switch kind {
        case .report(let report): report.title
        case .session(let owner): owner.taskName ?? owner.sessionTitle ?? "Untitled session"
        case .slot: "New session"
        }
    }

    public var reportId: String? {
        if case .report(let report) = kind { return report.id }
        return nil
    }

    public var blocks: Bool { items.contains(where: \.blocks) }
}

/// "Needs you" (decisions) and "You could" (suggestions), each a list of groups newest first.
public struct OpenItemSections: Equatable, Sendable {
    public let needsYou: [OpenItemGroup]
    public let youCould: [OpenItemGroup]

    public init(items: [OpenItem]) {
        let open = items.filter { $0.state == .open }
        needsYou = Self.groups(open.filter { $0.kind == .decision })
        youCould = Self.groups(open.filter { $0.kind == .act })
    }

    static func groups(_ items: [OpenItem]) -> [OpenItemGroup] {
        var order: [String] = []
        var members: [String: [OpenItem]] = [:]
        for item in items {
            let key =
                item.report.map { "report:\($0.id)" } ?? "owner:\(item.owner.sessionId ?? item.owner.kind.rawValue)"
            if members[key] == nil { order.append(key) }
            members[key, default: []].append(item)
        }
        let built = order.compactMap { key -> OpenItemGroup? in
            guard let rows = members[key], let first = rows.first else { return nil }
            let sorted = rows.sorted { ($0.number ?? Int.max) < ($1.number ?? Int.max) }
            if let report = first.report {
                return OpenItemGroup(
                    kind: .report(report), owner: first.owner, items: sorted,
                    date: IsoTimestamp.date(from: report.createdAt))
            }
            let kind: OpenItemGroup.Kind = first.owner.kind == .new ? .slot : .session(first.owner)
            let date = IsoTimestamp.date(from: first.owner.lastActivityAt ?? first.createdAt)
            return OpenItemGroup(kind: kind, owner: first.owner, items: sorted, date: date)
        }
        return built.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }
}

/// What the New Session screen says the next session takes over from the slot.
public enum SlotTakeover {
    /// "Takes over: 2 reports · 3 items", or `nil` while the slot holds nothing. `reports` are the
    /// reports the slot owns, whether or not an item of theirs is open.
    public static func line(items: [OpenItem], reports: [DynamicReport]) -> String? {
        let slotItems = items.filter { $0.state == .open && $0.owner.kind == .new }
        var reportIds = Set(slotItems.compactMap { $0.report?.id })
        for report in reports where report.owner.kind == .new { reportIds.insert(report.id) }
        var parts: [String] = []
        if !reportIds.isEmpty { parts.append(reportIds.count == 1 ? "1 report" : "\(reportIds.count) reports") }
        if !slotItems.isEmpty { parts.append(slotItems.count == 1 ? "1 item" : "\(slotItems.count) items") }
        return parts.isEmpty ? nil : "Takes over: " + parts.joined(separator: " · ")
    }
}

/// The Reports tile's number: unread reports over open decisions. A part that is zero is left out;
/// suggestions are not counted.
public enum ReportsBadge {
    public static func text(unread: Int, decisions: Int) -> String? {
        switch (unread > 0, decisions > 0) {
        case (true, true): "\(unread) / \(decisions)"
        case (true, false): "\(unread)"
        case (false, true): "/ \(decisions)"
        case (false, false): nil
        }
    }

    /// The Apps row's detail: "7 unread · 4 decisions".
    public static func detail(unread: Int, decisions: Int) -> String {
        var parts: [String] = []
        if unread > 0 { parts.append("\(unread) unread") }
        if decisions > 0 { parts.append(decisions == 1 ? "1 decision" : "\(decisions) decisions") }
        return parts.joined(separator: " · ")
    }
}

extension OpenItemOwner {
    /// The draft Add to message writes into: the session's own, or the New Session screen's for the
    /// slot; `nil` for nobody.
    public var draftKey: String? {
        switch kind {
        case .session: sessionId
        case .new: DraftKey.newSession
        case .nobody, .unrecognized: nil
        }
    }

    /// Whether a composer is there to take the lines: a session that is not closed, or the slot.
    public var hasLiveComposer: Bool {
        guard draftKey != nil else { return false }
        return kind == .new || !isClosed
    }
}

extension TransferTarget {
    /// The target that puts an item back with `owner`, for an Undo.
    public static func returning(to owner: OpenItemOwner) -> TransferTarget {
        switch owner.kind {
        case .session: owner.sessionId.map(TransferTarget.session) ?? .nobody
        case .new: .newSession
        case .nobody, .unrecognized: .nobody
        }
    }
}

/// A session the transfer sheet offers.
public struct TransferCandidate: Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    /// Running now; a closed one can still own items and is resumed from where they are read.
    public let isLive: Bool
    public let isScheduled: Bool
}

public enum TransferCandidates {
    /// The conversations of the namespace the sheet lists: most recently active first, a title
    /// match for `query`, the owner the subject has now left out.
    public static func list(sessions: [Session], excluding owner: String?, query: String) -> [TransferCandidate] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var kept: [(Session, String)] = []
        for session in sessions where session.id != owner {
            if let kind = session.kind, kind != .conversation { continue }
            let title = SessionListFormat.displayTitle(for: session)
            if !needle.isEmpty && !title.lowercased().contains(needle) { continue }
            kept.append((session, title))
        }
        kept.sort { ($0.0.lastActivityAt ?? "") > ($1.0.lastActivityAt ?? "") }
        return kept.map { session, title in
            TransferCandidate(
                id: session.id, title: title, isLive: session.state != .closed, isScheduled: session.taskId != nil)
        }
    }
}
