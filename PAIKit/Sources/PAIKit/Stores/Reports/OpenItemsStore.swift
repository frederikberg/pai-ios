import Foundation
import Observation

/// Open items: everything that waits on the reader or is offered to him, across sessions and
/// reports. "Needs you" is every open decision (``DecisionsStore/groups``); "You could" is every
/// open could-act item of a report, read here. A tap on an answer writes the same line a card or a
/// page writes into that session's draft; "Send them" sends that session's draft as it stands.
/// App-wide, so the Open items tile's count is current wherever the app is.
@MainActor
@Observable
public final class OpenItemsStore {
    public private(set) var acts: [OpenReportItem] = []
    public private(set) var errorMessage: String?
    /// The could-act items whose write is in flight, by ``OpenReportItem/id``.
    public private(set) var busy: Set<String> = []

    private let api: DynamicReportsApiClient
    /// The session each report answers to, read once per report.
    private var reportSessions: [String: String?] = [:]
    private var loadSequence = 0
    private var appliedLoad = 0

    public init(api: DynamicReportsApiClient) {
        self.api = api
    }

    /// Reads the open could-act items again. A failed read keeps what was shown.
    public func refresh() async {
        loadSequence += 1
        let sequence = loadSequence
        do {
            let items = try await api.getOpenReportItems()
            guard sequence > appliedLoad else { return }
            appliedLoad = sequence
            acts = items.filter { $0.item.kind == .act && $0.item.present }
            errorMessage = nil
            // Each report's session, so a line already in its draft shows as "in your message".
            var seen = Set<String>()
            for row in acts where seen.insert(row.report.id).inserted { _ = await sessionId(for: row) }
        } catch {
            errorMessage = (error as? PaiError)?.userMessage ?? "The open items could not be loaded."
        }
    }

    /// How many items wait: open decisions and open could-act items.
    public func count(decisions: DecisionsStore?) -> Int {
        (decisions?.open.count ?? 0) + acts.count
    }

    // MARK: - Could-act items

    /// The session whose draft a could-act item's line goes into: its report's session.
    public func sessionId(for row: OpenReportItem) async -> String? {
        if let known = reportSessions[row.report.id] { return known }
        guard let report = try? await api.getDynamicReport(id: row.report.id) else { return nil }
        reportSessions[row.report.id] = .some(report.sessionId)
        return report.sessionId
    }

    /// The answer a line of the draft gives the item, if its report's session is known.
    public func answerInDraft(_ row: OpenReportItem, drafts: ComposerDrafts) -> String? {
        guard case .some(.some(let sessionId)) = reportSessions[row.report.id] else { return nil }
        return AnswerLines.actAnswer(title: row.item.title, in: drafts.draftText(for: sessionId))
    }

    /// Do it (`do it`) or Other (his words): the item's line in its report's session draft, or
    /// removed when `answer` is `nil`.
    public func write(_ answer: String?, for row: OpenReportItem, drafts: ComposerDrafts) async {
        guard let sessionId = await sessionId(for: row) else {
            errorMessage = "This report has no session to send that to."
            return
        }
        let others = acts.filter { $0.report.id == row.report.id }.map(\.item.title)
        drafts.setDraftText(
            key: sessionId,
            text: AnswerLines.settingAct(
                title: row.item.title, others: others, answer: answer, in: drafts.draftText(for: sessionId)))
    }

    /// Todo or Not for me: the item leaves the list once the server took it.
    public func act(_ action: ReportItemAction, on row: OpenReportItem) async {
        busy.insert(row.id)
        defer { busy.remove(row.id) }
        do {
            let item = try await api.putReportItem(
                reportId: row.report.id, key: row.item.key, change: .action(action, note: nil))
            if item.state != "open" { acts.removeAll { $0.id == row.id } }
            errorMessage = nil
        } catch {
            errorMessage = (error as? PaiError)?.userMessage ?? "That could not be saved."
        }
    }

    // MARK: - Sending a session's draft

    /// How many lines of the session's draft answer something: "3 in your message".
    public static func linesInDraft(sessionId: String, drafts: ComposerDrafts) -> Int {
        AnswerLines.count(in: drafts.draftText(for: sessionId))
    }

    /// Sends the session's draft as it stands, attachments already uploaded onto it included, and
    /// empties the composer the way a Send there does.
    public static func sendDraft(sessionId: String, drafts: DraftStore, outbox: OutboxStore) {
        let draft = drafts.draft(for: sessionId)
        let text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let entry = OutboxEntry(
            target: .session(sessionId: sessionId), text: text,
            draftAttachmentIds: DraftAttachmentDisplay.claimableIds(draft.attachments, inlineUploadIds: []))
        drafts.clearAfterSend(key: sessionId)
        outbox.enqueue(entry)
    }
}
