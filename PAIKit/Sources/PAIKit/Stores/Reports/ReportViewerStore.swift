import Foundation
import Observation

public protocol DynamicReportsApiClient: Sendable {
    func listDynamicReports(_ query: ReportListQuery, before: String?) async throws -> DynamicReportsResponse
    func getDynamicReport(id: String) async throws -> DynamicReport
    func getDynamicReportPage(id: String) async throws -> String
    func deleteDynamicReport(id: String) async throws
    func markDynamicReportRead(id: String, version: Int, blocks: [String]?) async throws -> DynamicReport
    func markDynamicReportUnread(id: String) async throws -> DynamicReport
    func markAllDynamicReportsRead() async throws
    func recordDynamicReportViewed(id: String, seconds: Int, version: Int?, progress: Double?) async throws
    func putReportItem(reportId: String, key: String, change: ReportItemChange) async throws -> ReportItem
    func getOpenReportItems() async throws -> [OpenReportItem]
    func continueDynamicReport(id: String) async throws -> ReportContinuation
}

extension PaiApiClient: DynamicReportsApiClient {}

/// One write to a report item: a thumb, or Todo / Not for me / back to open with a note.
public enum ReportItemChange: Equatable, Sendable {
    case vote(Int)
    case action(ReportItemAction, note: String?)
}

/// Where the reader was in each report, for as long as the app stays loaded.
@MainActor
public final class ReportPositions {
    public static let shared = ReportPositions()
    var y: [String: Double] = [:]

    public init() {}
}

/// The state every item of a report shows, read from the report's items, the decisions store
/// and the session's draft: the one rule the page, Open items and the cards share.
public enum ReportItemStates {
    @MainActor
    public static func build(
        report: DynamicReport, decisions: DecisionsStore?, drafts: ComposerDrafts
    ) -> [String: ReportItemState] {
        let items = (report.items ?? []).filter(\.present)
        let draft = report.sessionId.map { drafts.draftText(for: $0) } ?? ""
        var states: [String: ReportItemState] = [:]
        for item in items {
            switch item.kind {
            case .decision:
                guard let card = item.decision else { continue }
                let live =
                    decisions?.bySession[card.sessionId]?.first(where: { $0.number == card.number })
                    ?? decisions?.open.first(where: { $0.id == card.id }) ?? card
                let inDraft = AnswerLines.decisionAnswers(in: drafts.draftText(for: live.sessionId))[live.number]
                states[item.key] = decisionState(live, inDraft: inDraft, vote: item.vote)
            case .act:
                let drafted = item.state == "open" ? AnswerLines.actAnswer(title: item.title, in: draft) : nil
                let settled = ["sent", "todo"].contains(item.state)
                states[item.key] = ReportItemState(
                    kind: "act", state: drafted == nil ? item.state : "drafted", pick: drafted ?? item.pick,
                    vote: item.vote, at: settled ? item.updatedAt : nil)
            case .topic, .unrecognized:
                states[item.key] = ReportItemState(kind: item.kind.rawValue, state: "open", vote: item.vote)
            }
        }
        return states
    }

    static func decisionState(_ decision: Decision, inDraft: String?, vote: Int) -> ReportItemState {
        let label = "D\(decision.number)"
        switch DecisionAnswerState.of(decision, draftAnswer: inDraft) {
        case .open: return ReportItemState(kind: "decision", state: "open", label: label, vote: vote)
        case .inMessage(let answer):
            return ReportItemState(kind: "decision", state: "drafted", label: label, pick: answer, vote: vote)
        case .answered(let answer):
            return ReportItemState(
                kind: "decision", state: "answered", label: label, answer: answer, vote: vote, at: decision.resolvedAt)
        case .withdrawn: return ReportItemState(kind: "decision", state: "withdrawn", label: label, vote: vote)
        case .moved(let target):
            return ReportItemState(
                kind: "decision", state: "moved", label: label, vote: vote, movedTo: target?.sessionTitle)
        }
    }
}

/// One report on screen: its page, the session's composer under it, and what the page's taps
/// do. A tap on an answer writes one line into the session's draft (``AnswerLines``); the reader
/// sends it with whatever else he types. The host side of ``ReportProtocol``; Swift port of
/// `ReportViewer.tsx`.
///
/// The view owns the web view and feeds this store every message the page posts as JSON
/// (``receive(json:)``); what the store answers it hands back for the view to deliver, so nothing
/// here needs WebKit.
@MainActor
@Observable
public final class ReportViewerStore {
    /// How long a report must be on screen before it counts as read; leaving earlier counts too.
    public static let readAfterSeconds: TimeInterval = 10

    public private(set) var report: DynamicReport?
    /// The page's HTML once fetched.
    public private(set) var pageHTML: String?
    public private(set) var errorMessage: String?
    /// A line for the foot of the screen: that a page published before the report kit is
    /// read-only, or a refusal.
    public private(set) var notice: String?
    public private(set) var isDeleted = false
    /// Whether the report's session can be opened by this reader, so its composer is shown under
    /// the page. Known before the page is.
    public private(set) var hasComposer = false
    /// Posts a message to the page outside a reply: `items`. Set by whoever owns the web view.
    @ObservationIgnored public var deliver: (@MainActor (String) -> Void)?

    public let reportID: String

    private let api: DynamicReportsApiClient
    private let drafts: ComposerDrafts
    private let decisions: DecisionsStore?
    private let scheduler: DraftScheduler
    private let sessionLoads: @MainActor (String) async -> Bool
    private let positions: ReportPositions
    private let clock: @MainActor () -> Date
    private var blocks: [String]?
    private var shownSince: Date?
    /// The furthest share of the page the reader reached since it appeared.
    private var furthestProgress: Double?
    private var readTimer: Task<Void, Never>?
    private var markedRead = false

    /// - Parameter sessionLoads: whether the session with this id can be opened by this reader.
    public init(
        reportID: String, api: DynamicReportsApiClient, drafts: ComposerDrafts, decisions: DecisionsStore?,
        scheduler: DraftScheduler = RealDraftScheduler(), positions: ReportPositions? = nil,
        clock: @escaping @MainActor () -> Date = { Date() },
        sessionLoads: @escaping @MainActor (String) async -> Bool = { _ in false }
    ) {
        self.reportID = reportID
        self.api = api
        self.drafts = drafts
        self.decisions = decisions
        self.scheduler = scheduler
        self.positions = positions ?? .shared
        self.clock = clock
        self.sessionLoads = sessionLoads
    }

    /// Fetches the report and its page. The page is fetched by the app, with the token, so the
    /// web view that shows it never holds one.
    public func load() async {
        errorMessage = nil
        do {
            async let row = api.getDynamicReport(id: reportID)
            async let html = api.getDynamicReportPage(id: reportID)
            let (loadedReport, loadedPage) = try await (row, html)
            report = loadedReport
            if loadedReport.format == .page {
                notice = "This report is read-only: answers given in it are not kept or sent."
            }
            // Before the page: its `init` says whether there is a composer.
            if let sessionId = loadedReport.sessionId { hasComposer = await sessionLoads(sessionId) }
            pageHTML = loadedPage
        } catch let error as PaiError {
            errorMessage = error.isNotFound ? "This report does not exist, or is not yours." : error.userMessage
        } catch {
            errorMessage = "The report could not be loaded."
        }
    }

    /// Reads the report again for its items (after a send, or when the stream says reports
    /// changed); the page is not reloaded unless the body changed.
    public func refresh() async {
        guard let current = try? await api.getDynamicReport(id: reportID) else { return }
        let bodyChanged = current.version != report?.version
        report = current
        if bodyChanged, let html = try? await api.getDynamicReportPage(id: reportID) {
            markedRead = false
            pageHTML = html
        }
    }

    /// Whether the page is one published before the report kit: shown as stored, read-only.
    public var isReadOnlyPage: Bool { report?.format == .page }

    /// Every item's state as the page should draw it now. Reads the draft and the decisions, so a
    /// view that reads it re-renders when either changes.
    public var itemStates: [String: ReportItemState] {
        guard let report, !isReadOnlyPage else { return [:] }
        return ReportItemStates.build(report: report, decisions: decisions, drafts: drafts)
    }

    /// The `items` message for the current state; a view delivers it whenever it changes.
    public var itemsMessage: String { ReportProtocol.itemsMessage(itemStates) }

    /// What the page posted, as JSON. Returns the JSON of the message to deliver to the page, if
    /// any: the `init` that answers `ready`.
    @discardableResult
    public func receive(json: String) -> String? {
        guard let message = ReportProtocol.parse(json: json), let report else { return nil }
        switch message {
        case .ready:
            if isReadOnlyPage {
                return ReportProtocol.readOnlyInitMessage(
                    answers: report.answers ?? [:], position: positions.y[reportID])
            }
            return ReportProtocol.initMessage(
                items: itemStates, can: ReportProtocol.Can(todo: true, send: hasComposer), seen: report.seen,
                position: positions.y[reportID])
        case .position(let y, let share):
            positions.y[reportID] = y
            if let share { furthestProgress = max(furthestProgress ?? 0, share) }
        case .blocks(let fingerprints):
            blocks = fingerprints
        case .pick(let key, let answer):
            guard !isReadOnlyPage else { return nil }
            // Every tap is answered with the item's state, or with why it was not taken.
            if let refusal = pick(key: key, answer: answer) {
                return ReportProtocol.failedMessage(key: key, text: refusal)
            }
            return itemsMessage
        case .vote(let key, let value):
            guard !isReadOnlyPage else { return nil }
            Task { await write(key: key, change: .vote(value)) }
        case .act(let key, let action, let note):
            guard !isReadOnlyPage else { return nil }
            if action != .reopen, let sessionId = report.sessionId,
                let item = report.items?.first(where: { $0.key == key }), item.kind == .act
            {
                // Todo or Not for me on an item whose line is in the message takes the line out.
                drafts.setDraftText(
                    key: sessionId,
                    text: AnswerLines.settingAct(title: item.title, answer: nil, in: drafts.draftText(for: sessionId)))
            }
            Task { await write(key: key, change: .action(action, note: note)) }
        }
        return nil
    }

    /// A tap in the page: the answer's line goes into the draft of the session it answers.
    /// Returns why it could not, or `nil` once the line is written.
    private func pick(key: String, answer: String?) -> String? {
        guard let report, let item = report.items?.first(where: { $0.key == key && $0.present }) else {
            return "This item is no longer in the report."
        }
        guard hasComposer else { return "There is no session to send this to." }
        switch item.kind {
        case .decision:
            guard let card = item.decision else { return "This decision has no card to answer." }
            let live = decisions?.bySession[card.sessionId]?.first(where: { $0.number == card.number }) ?? card
            guard live.state == .open else { return "This decision is no longer open." }
            if let decisions {
                decisions.write(answer, for: live, drafts: drafts)
            } else {
                drafts.setDraftText(
                    key: live.sessionId,
                    text: AnswerLines.settingDecision(
                        live.number, answer: answer, in: drafts.draftText(for: live.sessionId)))
            }
        case .act:
            guard let sessionId = report.sessionId else { return "There is no session to send this to." }
            guard item.state == "open" else { return "This item is no longer open." }
            let others = (report.items ?? []).filter { $0.kind == .act && $0.present }.map(\.title)
            drafts.setDraftText(
                key: sessionId,
                text: AnswerLines.settingAct(
                    title: item.title, others: others, answer: answer, in: drafts.draftText(for: sessionId)))
        case .topic, .unrecognized:
            return "This item takes no answer."
        }
        return nil
    }

    /// A thumb or a could-act action, written to the server; the page hears the item's new
    /// state, or why it was not taken.
    public func write(key: String, change: ReportItemChange) async {
        do {
            let item = try await api.putReportItem(reportId: reportID, key: key, change: change)
            replace(item)
            deliver?(itemsMessage)
        } catch {
            deliver?(
                ReportProtocol.failedMessage(
                    key: key, text: (error as? PaiError)?.userMessage ?? "That could not be saved."))
        }
    }

    private func replace(_ item: ReportItem) {
        guard let current = report, var items = current.items,
            let index = items.firstIndex(where: { $0.key == item.key })
        else { return }
        items[index] = item
        report = current.replacing(items: items)
    }

    // MARK: - Reading

    /// The report is on screen: after ``readAfterSeconds`` it counts as read.
    public func appeared() {
        shownSince = clock()
        furthestProgress = nil
        readTimer?.cancel()
        readTimer = Task { [weak self, scheduler] in
            try? await scheduler.sleep(seconds: Self.readAfterSeconds)
            guard !Task.isCancelled else { return }
            await self?.markRead()
        }
    }

    /// The report left the screen (or the app went to the background): it counts as read, and
    /// the time it was on screen is recorded.
    public func leave() async {
        readTimer?.cancel()
        readTimer = nil
        if let since = shownSince {
            shownSince = nil
            let seconds = Int(clock().timeIntervalSince(since).rounded())
            if seconds >= 1 {
                try? await api.recordDynamicReportViewed(
                    id: reportID, seconds: min(seconds, 86_400), version: report?.version, progress: furthestProgress)
            }
        }
        await markRead()
    }

    private func markRead() async {
        guard !markedRead, let report else { return }
        markedRead = true
        if let updated = try? await api.markDynamicReportRead(id: reportID, version: report.version, blocks: blocks) {
            self.report = report.replacing(unread: updated.unread, readAt: updated.readAt, openItems: updated.openItems)
        } else {
            markedRead = false
        }
    }

    public func markUnread() async -> Bool {
        readTimer?.cancel()
        readTimer = nil
        do {
            _ = try await api.markDynamicReportUnread(id: reportID)
            markedRead = true
            return true
        } catch {
            notice = "The report could not be marked unread."
            return false
        }
    }

    // MARK: - Continue in a new session

    /// What the new-session screen opens with to continue this report elsewhere.
    public func continuation() async -> ReportContinuation? {
        do {
            return try await api.continueDynamicReport(id: reportID)
        } catch {
            notice = (error as? PaiError)?.userMessage ?? "Could not prepare a new session."
            return nil
        }
    }

    public func dismissNotice() {
        notice = nil
    }

    /// Deletes the report for good. Returns whether it is gone.
    public func delete() async -> Bool {
        do {
            try await api.deleteDynamicReport(id: reportID)
            isDeleted = true
            return true
        } catch {
            notice = "The report could not be deleted."
            return false
        }
    }
}
