import Foundation

/// Swift port of `pai-cloud/web/src/api/types.ts`'s `DynamicReport` (`wire.DynamicReportWire`): one
/// report in the Reports app. `pai-cloud` owns this contract (`docs/architecture/dynamic-reports.md`);
/// this file mirrors it.
public struct DynamicReport: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    /// The owner session (``owner``'s); `nil` while the slot or nobody owns the report.
    public let sessionId: String?
    public let sessionTitle: String?
    /// Who owns the report and its items: a session, the slot or nobody.
    public let owner: OpenItemOwner
    /// The session that published it, which never changes; `nil` for a report a program filed.
    public let writerSessionId: String?
    public let writerSessionTitle: String?
    /// Taken out of the inbox by the reader.
    public let archived: Bool
    /// The PAI link that opens the report in the app.
    public let url: String
    public let createdAt: String
    public let updatedAt: String
    public let kind: DynamicReportKind
    public let format: DynamicReportFormat
    /// A PAI report's type, and its family (the slug's part before the first `-`).
    public let slug: String?
    public let family: String?
    /// The lead the list shows.
    public let summary: String?
    /// Goes up when a republish changes the body; the report then reads unread again.
    public let version: Int
    public let unread: Bool
    public let readAt: String?
    public let readMinutes: Int
    /// What still waits in the report: open decisions and open could-act items.
    public let openItems: ReportOpenItems
    /// The detail (`GET /api/dynamic-reports/{id}`) only: every item in reading order.
    public let items: [ReportItem]?
    /// The detail only: the block fingerprints of the reader's last read when the report changed
    /// since, else `nil`.
    public let seen: [String]?
    /// What the reader answered in a page published before the report kit (`format` `page`),
    /// shown as stored; such a page is read-only.
    public let answers: [String: PaiJSONValue]?
    /// How many decisions the report holds and how many are answered.
    public let decisions: ReportDecisionCount?

    enum CodingKeys: String, CodingKey {
        case id, title, url, kind, format, slug, family, summary, version, unread, items, seen, answers, decisions
        case owner, archived
        case sessionId = "session_id"
        case sessionTitle = "session_title"
        case writerSessionId = "writer_session_id"
        case writerSessionTitle = "writer_session_title"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case readAt = "read_at"
        case readMinutes = "read_minutes"
        case openItems = "open_items"
    }

    public init(
        id: String, title: String, sessionId: String?, sessionTitle: String?, url: String, createdAt: String,
        updatedAt: String, kind: DynamicReportKind = .session, format: DynamicReportFormat = .content,
        slug: String? = nil, family: String? = nil, summary: String? = nil, version: Int = 1, unread: Bool = false,
        readAt: String? = nil, readMinutes: Int = 1, openItems: ReportOpenItems = ReportOpenItems(),
        items: [ReportItem]? = nil, seen: [String]? = nil, answers: [String: PaiJSONValue]? = nil,
        decisions: ReportDecisionCount? = nil, owner: OpenItemOwner = OpenItemOwner(),
        writerSessionId: String? = nil, writerSessionTitle: String? = nil, archived: Bool = false
    ) {
        self.owner = owner
        self.writerSessionId = writerSessionId
        self.writerSessionTitle = writerSessionTitle
        self.archived = archived
        self.id = id
        self.title = title
        self.sessionId = sessionId
        self.sessionTitle = sessionTitle
        self.url = url
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.kind = kind
        self.format = format
        self.slug = slug
        self.family = family
        self.summary = summary
        self.version = version
        self.unread = unread
        self.readAt = readAt
        self.readMinutes = readMinutes
        self.openItems = openItems
        self.items = items
        self.seen = seen
        self.answers = answers
        self.decisions = decisions
    }
}

extension DynamicReport {
    /// This report with the fields a write changed, everything else kept.
    public func replacing(
        items: [ReportItem]? = nil, unread: Bool? = nil, readAt: String?? = nil, openItems: ReportOpenItems? = nil,
        archived: Bool? = nil
    ) -> DynamicReport {
        DynamicReport(
            id: id, title: title, sessionId: sessionId, sessionTitle: sessionTitle, url: url, createdAt: createdAt,
            updatedAt: updatedAt, kind: kind, format: format, slug: slug, family: family, summary: summary,
            version: version, unread: unread ?? self.unread, readAt: readAt ?? self.readAt,
            readMinutes: readMinutes, openItems: openItems ?? self.openItems, items: items ?? self.items, seen: seen,
            answers: answers, decisions: decisions, owner: owner, writerSessionId: writerSessionId,
            writerSessionTitle: writerSessionTitle, archived: archived ?? self.archived)
    }
}

/// `session`: a page a session published; `pai`: a report the report engine filed.
public enum DynamicReportKind: LenientWireEnum, Encodable {
    case session, pai
    case unrecognized(String)

    public static let knownValues: [String: DynamicReportKind] = ["session": .session, "pai": .pai]

    public var rawValue: String {
        switch self {
        case .session: "session"
        case .pai: "pai"
        case .unrecognized(let raw): raw
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// What the stored body is: a finished page served as stored (every report published before the
/// report kit, read-only now), or a fragment or markdown the server draws in its report kit.
public enum DynamicReportFormat: LenientWireEnum, Encodable {
    case page, content, markdown
    case unrecognized(String)

    public static let knownValues: [String: DynamicReportFormat] = [
        "page": .page, "content": .content, "markdown": .markdown,
    ]

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .page: try container.encode("page")
        case .content: try container.encode("content")
        case .markdown: try container.encode("markdown")
        case .unrecognized(let raw): try container.encode(raw)
        }
    }
}

/// How many decisions a report holds and how many of them are answered.
public struct ReportDecisionCount: Codable, Sendable, Equatable {
    public let answered: Int
    public let total: Int

    public init(answered: Int, total: Int) {
        self.answered = answered
        self.total = total
    }
}

/// What still waits in a report.
public struct ReportOpenItems: Codable, Sendable, Equatable {
    public let decisions: Int
    public let acts: Int

    public init(decisions: Int = 0, acts: Int = 0) {
        self.decisions = decisions
        self.acts = acts
    }

    /// What the list's muted line says waits inside, or `nil` when nothing does.
    public var label: String? {
        var parts: [String] = []
        if decisions > 0 { parts.append(decisions == 1 ? "1 decision" : "\(decisions) decisions") }
        if acts > 0 { parts.append(acts == 1 ? "1 suggestion" : "\(acts) suggestions") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// `decision`, `act` (a could-act item) or `topic` (a votable topic).
public enum ReportItemKind: LenientWireEnum, Encodable {
    case decision, act, topic
    case unrecognized(String)

    public static let knownValues: [String: ReportItemKind] = ["decision": .decision, "act": .act, "topic": .topic]

    public var rawValue: String {
        switch self {
        case .decision: "decision"
        case .act: "act"
        case .topic: "topic"
        case .unrecognized(let raw): raw
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// One element an agent marked inside a report (`wire.ReportItemWire`). A decision has a real card
/// behind it (`decision`); a could-act item keeps its own state here. The text of an answer not
/// yet sent lives in the session's draft, never here.
public struct ReportItem: Codable, Sendable, Equatable, Identifiable {
    public let key: String
    public let kind: ReportItemKind
    public let title: String
    public let detail: String
    /// `open`, `sent`, `todo`, `dismissed`, `closed`; a decision item mirrors its card.
    public let state: String
    /// The text sent with Do it or Other.
    public let pick: String?
    /// -1, 0 (none) or 1.
    public let vote: Int
    public let decision: Decision?
    public let todoId: String?
    /// The open item behind a decision or a suggestion; `nil` for a topic.
    public let item: OpenItem?
    /// False once a republish no longer holds the item.
    public let present: Bool
    public let updatedAt: String

    public var id: String { key }

    enum CodingKeys: String, CodingKey {
        case key, kind, title, detail, state, pick, vote, decision, present, item
        case todoId = "todo_id"
        case updatedAt = "updated_at"
    }

    public init(
        key: String, kind: ReportItemKind, title: String, detail: String = "", state: String = "open",
        pick: String? = nil, vote: Int = 0, decision: Decision? = nil, todoId: String? = nil, present: Bool = true,
        updatedAt: String = "", item: OpenItem? = nil
    ) {
        self.item = item
        self.key = key
        self.kind = kind
        self.title = title
        self.detail = detail
        self.state = state
        self.pick = pick
        self.vote = vote
        self.decision = decision
        self.todoId = todoId
        self.present = present
        self.updatedAt = updatedAt
    }
}

/// `facets` of the list: counts over the caller's whole list, whatever the filters.
public struct ReportFacets: Codable, Sendable, Equatable {
    public struct Kinds: Codable, Sendable, Equatable {
        public let session: Int
        public let pai: Int

        public init(session: Int = 0, pai: Int = 0) {
            self.session = session
            self.pai = pai
        }
    }

    public struct Family: Codable, Sendable, Equatable, Identifiable {
        public let family: String
        public let total: Int
        public let unread: Int
        public var id: String { family }

        public init(family: String, total: Int, unread: Int) {
            self.family = family
            self.total = total
            self.unread = unread
        }
    }

    /// Unread among the reports not archived.
    public let unread: Int
    public let archived: Int
    public let kinds: Kinds
    public let families: [Family]

    public init(unread: Int = 0, archived: Int = 0, kinds: Kinds = Kinds(), families: [Family] = []) {
        self.archived = archived
        self.unread = unread
        self.kinds = kinds
        self.families = families
    }
}

/// `GET /api/dynamic-reports` — newest first, and the facets of the whole list.
public struct DynamicReportsResponse: Codable, Sendable, Equatable {
    public let reports: [DynamicReport]
    public let facets: ReportFacets?

    public init(reports: [DynamicReport], facets: ReportFacets? = nil) {
        self.reports = reports
        self.facets = facets
    }
}

/// `GET` of one report and the read routes: `{report}`.
public struct DynamicReportResponse: Codable, Sendable, Equatable {
    public let report: DynamicReport

    public init(report: DynamicReport) {
        self.report = report
    }
}

/// `GET /api/dynamic-reports/items?open=true` — one open could-act item with its report.
public struct OpenReportItem: Codable, Sendable, Equatable, Identifiable {
    public struct Report: Codable, Sendable, Equatable {
        public let id: String
        public let title: String
        public let kind: DynamicReportKind
        public let slug: String?
        public let createdAt: String
        public let url: String
        /// The session that wrote the report, where a could-act item's answer line goes.
        public let sessionId: String?

        enum CodingKeys: String, CodingKey {
            case id, title, kind, slug, url
            case createdAt = "created_at"
            case sessionId = "session_id"
        }

        public init(
            id: String, title: String, kind: DynamicReportKind = .pai, slug: String? = nil, createdAt: String = "",
            url: String = "", sessionId: String? = nil
        ) {
            self.sessionId = sessionId
            self.id = id
            self.title = title
            self.kind = kind
            self.slug = slug
            self.createdAt = createdAt
            self.url = url
        }
    }

    public let report: Report
    public let item: ReportItem
    public var id: String { "\(report.id)/\(item.key)" }

    public init(report: Report, item: ReportItem) {
        self.report = report
        self.item = item
    }
}

public struct OpenReportItemsResponse: Codable, Sendable, Equatable {
    public let items: [OpenReportItem]

    public init(items: [OpenReportItem]) {
        self.items = items
    }
}

/// `POST /api/dynamic-reports/{id}/continue`: what the new-session screen opens with.
public struct ReportContinuation: Codable, Sendable, Equatable {
    public let workingDir: String?
    public let text: String

    enum CodingKeys: String, CodingKey {
        case text
        case workingDir = "working_dir"
    }

    public init(workingDir: String?, text: String) {
        self.workingDir = workingDir
        self.text = text
    }
}
