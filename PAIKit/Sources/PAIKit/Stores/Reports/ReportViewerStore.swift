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
    func putReportItemVote(reportId: String, key: String, vote: Int) async throws -> ReportItem
    func setDynamicReportArchived(id: String, archived: Bool) async throws -> DynamicReport
    func pickOpenItem(id: String, pick: String?) async throws -> OpenItem
    func todoOpenItem(id: String) async throws -> OpenItem
    func dismissOpenItem(id: String) async throws -> OpenItem
    func reopenOpenItem(id: String) async throws -> OpenItem
}

extension PaiApiClient: DynamicReportsApiClient {}

/// Where the reader was in each report, for as long as the app stays loaded.
@MainActor
public final class ReportPositions {
    public static let shared = ReportPositions()
    var y: [String: Double] = [:]

    public init() {}
}

/// Who owns a report, as its bar draws it.
public enum ReportOwnerState: Equatable, Sendable {
    /// A session that is running: its composer sits under the page.
    case live
    /// A session that is closed: Resume brings it back in place.
    case closed
    /// The New Session screen's next session.
    case slot
    case nobody
}

/// One report on screen: its page, its items, its owner. A tap on an answer in the page stores
/// the pick on the item; Add to message writes the picked items' lines into the owner's draft,
/// which the reader sends himself. The host side of ``ReportProtocol``; Swift port of
/// `ReportViewer.tsx`.
///
/// The view owns the web view and feeds this store every message the page posts as JSON
/// (``receive(json:)``); what the store answers it hands back for the view to deliver, so nothing
/// here needs WebKit.
@MainActor
@Observable
public final class ReportViewerStore {
    public private(set) var report: DynamicReport?
    /// The page's HTML once fetched.
    public private(set) var pageHTML: String?
    public private(set) var errorMessage: String?
    /// A line for the foot of the screen: that a page published before the report kit is
    /// read-only, or a refusal.
    public private(set) var notice: String?
    public private(set) var isDeleted = false
    /// Whether the owner session can be opened by this reader. Known before the page is.
    public private(set) var ownerLoads = false
    /// Posts a message to the page outside a reply: `items`. Set by whoever owns the web view.
    @ObservationIgnored public var deliver: (@MainActor (String) -> Void)?
    /// An arrow key pressed in the page. Set by whoever pages between reports.
    @ObservationIgnored public var onNav: (@MainActor (ReportNavDirection) -> Void)?

    public let reportID: String

    private let api: DynamicReportsApiClient
    private let pickSaver: PickSaver
    private let viewerIsGuest: Bool
    private let drafts: ComposerDrafts
    private let sessionLoads: @MainActor (String) async -> Bool
    private let positions: ReportPositions
    private let clock: @MainActor () -> Date
    private var blocks: [String]?
    private var shownSince: Date?
    /// The furthest share of the page the reader reached since it appeared.
    private var furthestProgress: Double?
    private var markedRead = false
    /// Whether the read the server took last was sent before the page's block fingerprints
    /// arrived, so one more read is owed to carry them. A mark unread clears it: the reader's
    /// choice stands.
    private var readOwesBlocks = false

    /// - Parameter sessionLoads: whether the session with this id can be opened by this reader.
    /// - Parameter pickSaver: the app-wide saver of picks, shared with the cards; one of its own
    ///   when none is given.
    public init(
        reportID: String, api: DynamicReportsApiClient, drafts: ComposerDrafts, positions: ReportPositions? = nil,
        clock: @escaping @MainActor () -> Date = { Date() },
        sessionLoads: @escaping @MainActor (String) async -> Bool = { _ in false },
        viewerIsGuest: Bool = false, pickSaver: PickSaver? = nil
    ) {
        self.viewerIsGuest = viewerIsGuest
        self.reportID = reportID
        self.api = api
        self.pickSaver = pickSaver ?? PickSaver(send: { id, pick in try await api.pickOpenItem(id: id, pick: pick) })
        self.drafts = drafts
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
            report = withPendingPicks(loadedReport)
            if loadedReport.format == .page {
                notice = "This report is read-only: answers given in it are not kept or sent."
            } else if !viewerIsGuest, loadedReport.namespace != nil {
                notice = "This is a guest's report: you can read it, not answer or send from it."
            }
            if let sessionId = loadedReport.owner.sessionId { ownerLoads = await sessionLoads(sessionId) }
            pageHTML = loadedPage
        } catch let error as PaiError {
            errorMessage = error.isNotFound ? "This report does not exist, or is not yours." : error.userMessage
        } catch {
            errorMessage = "The report could not be loaded."
        }
    }

    /// Reads the report again for its items and owner (after a send, or when the stream says
    /// reports changed); the page is not reloaded unless the body changed.
    public func refresh() async {
        guard report != nil, let current = try? await api.getDynamicReport(id: reportID) else { return }
        let bodyChanged = current.version != report?.version
        report = withPendingPicks(current)
        if let sessionId = current.owner.sessionId { ownerLoads = await sessionLoads(sessionId) }
        if bodyChanged, let html = try? await api.getDynamicReportPage(id: reportID) {
            markedRead = false
            readOwesBlocks = false
            blocks = nil
            pageHTML = html
        }
    }

    /// Whether the page is one published before the report kit: shown as stored, read-only.
    public var isReadOnlyPage: Bool { report?.format == .page }

    /// A report of a guest's namespace, opened by Freddy: shown, never answered, no bar. A guest's
    /// own namespace is where they belong, so for them nothing is foreign.
    public var isForeign: Bool { !viewerIsGuest && report?.namespace != nil }

    private var isReadOnly: Bool { isReadOnlyPage || isForeign }

    /// The owner as the bar draws it. `session` is the owner session as the session list holds
    /// it, which follows a resume live; without it the report's own word on the owner counts.
    public func ownerState(session: Session?) -> ReportOwnerState {
        guard let owner = report?.owner else { return .nobody }
        switch owner.kind {
        case .session:
            if let session { return SessionListDomain.replacesComposer(session, ownsTake: false) ? .closed : .live }
            return owner.isClosed ? .closed : .live
        case .new: return .slot
        case .nobody, .unrecognized: return .nobody
        }
    }

    /// The report's open items in reading order.
    public var openItems: [OpenItem] {
        (report?.items ?? []).filter(\.present).compactMap(\.item).filter { $0.state == .open }
    }

    /// The owner's message draft, where Add to message writes the picks' lines.
    private var ownerDraft: String { report?.owner.draftKey.map { drafts.draftText(for: $0) } ?? "" }

    /// Every item's state as the page should draw it now. Reads the owner's draft, so a view that
    /// reads it re-renders when the draft changes.
    public var itemStates: [String: ReportItemState] {
        guard let report, !isReadOnly else { return [:] }
        let draft = ownerDraft
        var states: [String: ReportItemState] = [:]
        for entry in (report.items ?? []).filter(\.present) {
            guard let item = entry.item else {
                states[entry.key] = ReportItemState(kind: entry.kind.rawValue, state: "open", vote: entry.vote)
                continue
            }
            let inMessage = OpenItemDraftState.of(item, draft: draft) != .none
            states[entry.key] = ReportItemState(
                kind: item.kind.rawValue, state: item.state.rawValue, label: item.label, answer: item.answer,
                pick: item.state == .open ? item.pick : nil, vote: entry.vote,
                inMessage: inMessage, at: item.resolvedAt,
                movedTo: item.movedTo?.sessionTitle)
        }
        return states
    }

    /// The `items` message for the current state; a view delivers it whenever it changes.
    public var itemsMessage: String { ReportProtocol.itemsMessage(itemStates) }

    /// What the page posted, as JSON. Returns the JSON of the message to deliver to the page, if
    /// any: the `init` that answers `ready`. Writes are answered once the server has them.
    @discardableResult
    public func receive(json: String) -> String? {
        guard let message = ReportProtocol.parse(json: json), let report else { return nil }
        switch message {
        case .ready:
            return ReportProtocol.initMessage(
                items: itemStates, seen: report.seen, position: positions.y[reportID])
        case .position(let y, let share):
            positions.y[reportID] = y
            if let share { furthestProgress = max(furthestProgress ?? 0, share) }
        case .blocks(let fingerprints):
            blocks = fingerprints
            // The fingerprints come once the page has drawn, after the read that opening counted:
            // a second read keeps them for the change marks of the next version.
            if readOwesBlocks { Task { await markReadNow() } }
        case .nav(let direction):
            onNav?(direction)
        case .pick(let key, let answer):
            guard !isReadOnly else { return nil }
            Task { await pick(key: key, answer: answer) }
        case .vote(let key, let value):
            guard !isReadOnly else { return nil }
            Task { await vote(key: key, value: value) }
        case .act(let key, let action, let note):
            guard !isReadOnly else { return nil }
            Task {
                await write(key: key) { api, id in
                    switch action {
                    case .todo:
                        // The words in the open Other field go with the todo, even when their
                        // pick is still on its way.
                        if let note, !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            _ = try await api.pickOpenItem(id: id, pick: note)
                        }
                        return try await api.todoOpenItem(id: id)
                    case .dismiss: return try await api.dismissOpenItem(id: id)
                    case .reopen: return try await api.reopenOpenItem(id: id)
                    }
                }
            }
        }
        return nil
    }

    /// A write on the open item behind `key`; the page hears the item's new state, or why it was
    /// not taken.
    private func write(
        key: String, _ change: @escaping @Sendable (DynamicReportsApiClient, String) async throws -> OpenItem
    ) async {
        guard let entry = report?.items?.first(where: { $0.key == key && $0.present }), let item = entry.item else {
            deliver?(ReportProtocol.failedMessage(key: key, text: "This item takes no answer here."))
            return
        }
        do {
            setItem(try await change(api, item.id), key: key)
            deliver?(itemsMessage)
        } catch {
            deliver?(
                ReportProtocol.failedMessage(
                    key: key, text: (error as? PaiError)?.userMessage ?? "That could not be saved."))
        }
    }

    /// A tapped option or the words under Other…: kept and sent again until the server has them.
    /// While it is on its way the page shows the pick, with a line saying it is not saved yet; the
    /// saved item takes that line away.
    private func pick(key: String, answer: String?) async {
        guard let entry = report?.items?.first(where: { $0.key == key && $0.present }), let item = entry.item else {
            deliver?(ReportProtocol.failedMessage(key: key, text: "This item takes no answer here."))
            return
        }
        do {
            let saved = try await pickSaver.save(item.id, pick: answer) { [weak self] in
                guard let self, let waiting = self.currentItem(key: key) else { return }
                self.setItem(waiting.picking(answer), key: key)
                self.deliver?(ReportProtocol.failedMessage(key: key, text: "Not saved yet: trying again."))
            }
            setItem(saved, key: key)
            deliver?(itemsMessage)
        } catch {
            deliver?(
                ReportProtocol.failedMessage(
                    key: key, text: (error as? PaiError)?.userMessage ?? "That could not be saved."))
        }
    }

    private func currentItem(key: String) -> OpenItem? {
        report?.items?.first(where: { $0.key == key && $0.present })?.item
    }

    /// The report's row for `key` with `item` as its open item; the page is told by the caller.
    private func setItem(_ item: OpenItem, key: String) {
        replace(key: key) { $0.with(item: item) }
    }

    /// The report with every pick still on its way laid over the server's version of its items.
    private func withPendingPicks(_ report: DynamicReport) -> DynamicReport {
        guard let items = report.items else { return report }
        let laid = items.map { entry -> ReportItem in
            guard let item = entry.item, item.state == .open, let pending = pickSaver.pending(for: item.id) else {
                return entry
            }
            return entry.with(item: item.picking(pending.text))
        }
        return report.replacing(items: laid)
    }

    private func vote(key: String, value: Int) async {
        do {
            let updated = try await api.putReportItemVote(reportId: reportID, key: key, vote: value)
            replace(key: key) { old in
                ReportItem(
                    key: old.key, kind: old.kind, title: old.title, detail: old.detail, state: old.state,
                    pick: old.pick, vote: updated.vote, decision: old.decision, todoId: old.todoId,
                    present: old.present, updatedAt: updated.updatedAt, item: old.item)
            }
            deliver?(itemsMessage)
        } catch {
            deliver?(
                ReportProtocol.failedMessage(
                    key: key, text: (error as? PaiError)?.userMessage ?? "That could not be saved."))
        }
    }

    private func replace(key: String, _ change: (ReportItem) -> ReportItem) {
        guard let current = report, var items = current.items,
            let index = items.firstIndex(where: { $0.key == key })
        else { return }
        items[index] = change(items[index])
        report = current.replacing(items: items)
    }

    // MARK: - Reading

    /// The report is on screen: opening it marks it read at once, and its time on screen counts
    /// from now.
    public func appeared() {
        shownSince = clock()
        furthestProgress = nil
        Task { await markRead() }
    }

    /// The report left the screen (or the app went to the background): the time it was on screen
    /// is recorded.
    public func leave() async {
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
        let sentBlocks = blocks
        if let updated = try? await api.markDynamicReportRead(id: reportID, version: report.version, blocks: sentBlocks)
        {
            readOwesBlocks = sentBlocks == nil
            self.report = report.replacing(unread: updated.unread, readAt: updated.readAt, openItems: updated.openItems)
            // The fingerprints may have arrived while this read was on its way.
            if readOwesBlocks && blocks != nil { await markReadNow() }
        } else {
            markedRead = false
        }
    }

    /// Mark read from the menu, after a mark unread.
    public func markReadNow() async {
        markedRead = false
        await markRead()
    }

    public func markUnread() async -> Bool {
        do {
            let updated = try await api.markDynamicReportUnread(id: reportID)
            report = report?.replacing(unread: updated.unread, readAt: .some(updated.readAt))
            markedRead = true
            readOwesBlocks = false
            return true
        } catch {
            notice = "The report could not be marked unread."
            return false
        }
    }

    /// Into the archive or out of it. Returns whether the server took it.
    public func setArchived(_ archived: Bool) async -> Bool {
        do {
            let updated = try await api.setDynamicReportArchived(id: reportID, archived: archived)
            report = report?.replacing(archived: updated.archived)
            return true
        } catch {
            notice = (error as? PaiError)?.userMessage ?? "The report could not be moved."
            return false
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

extension ReportItem {
    /// This row with another open item behind it, nothing else changed.
    fileprivate func with(item: OpenItem) -> ReportItem {
        ReportItem(
            key: key, kind: kind, title: title, detail: detail, state: state, pick: pick, vote: vote,
            decision: decision, todoId: todoId, present: present, updatedAt: updatedAt, item: item)
    }
}
