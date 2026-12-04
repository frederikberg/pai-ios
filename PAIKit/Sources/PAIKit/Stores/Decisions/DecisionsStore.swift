import Foundation
import Observation

public protocol DecisionsApiClient: Sendable {
    func getOpenDecisions() async throws -> OpenDecisionsResponse
    func getSessionDecisions(sessionId: String) async throws -> SessionDecisionsResponse
    func withdrawDecision(sessionId: String, number: Int) async throws -> Decision
    func takeDecision(sessionId: String, number: Int, into takerId: String) async throws -> TakenDecision
}

extension PaiApiClient: DecisionsApiClient {}

/// Every open decision across the caller's sessions and every decision of each session a
/// transcript shows. Swift port of `stores/decisions.ts`. App-wide: the pin above a transcript,
/// the cards inside its replies, Open items, the cards in a report page and the Apps row's count
/// all read it, refreshed on the notification stream's `decisions` event, on every stream
/// (re)connect and when a decision view appears.
///
/// An answer not yet sent is a line of the session's draft (``AnswerLines``), so this store
/// holds no picks: tapping an answer anywhere writes that line, and a card reads "in your
/// message" from the draft itself.
@MainActor
@Observable
public final class DecisionsStore {
    public private(set) var open: [Decision] = []
    /// Every decision, in any state, of each session a transcript watches, by number — what the
    /// cards inside its replies draw. A session is absent until its first read lands.
    public private(set) var bySession: [String: [Decision]] = [:]

    private let api: DecisionsApiClient
    private let capabilities: @MainActor () -> Capabilities
    /// Reads are numbered as they start; a response applies only when it is newer than the last
    /// one applied. Judging by "newest started" instead would let a newer read that failed or was
    /// cancelled void an older one that succeeded, leaving the list as it was.
    private var refreshSequence = 0
    private var appliedRefresh = 0
    private var sessionSequences: [String: Int] = [:]
    private var appliedSession: [String: Int] = [:]
    /// How many shown transcripts watch each session.
    private var watchers: [String: Int] = [:]

    public init(api: DecisionsApiClient, capabilities: @escaping @MainActor () -> Capabilities) {
        self.api = api
        self.capabilities = capabilities
    }

    /// Whether this account may see decisions at all.
    public var mayDecide: Bool { capabilities().canOpenDecisions }

    /// One session's open decisions, by number.
    public func decisions(forSession sessionId: String) -> [Decision] {
        Self.sessionDecisions(open, sessionId: sessionId)
    }

    public nonisolated static func sessionDecisions(_ decisions: [Decision], sessionId: String) -> [Decision] {
        decisions.filter { $0.sessionId == sessionId }.sorted { $0.number < $1.number }
    }

    /// The open decisions grouped by session, a report's decisions apart from the rest of its
    /// session as one group of their own; groups holding a blocking decision first, then the group
    /// with the newest decision (the server lists newest first).
    public var groups: [DecisionGroup] { Self.groups(open) }

    public nonisolated static func groups(_ decisions: [Decision]) -> [DecisionGroup] {
        var order: [String] = []
        var members: [String: [Decision]] = [:]
        for decision in decisions {
            let key = decision.reportId.map { "report:\($0)" } ?? decision.sessionId
            if members[key] == nil { order.append(key) }
            members[key, default: []].append(decision)
        }
        let built = order.map { key -> DecisionGroup in
            let rows = (members[key] ?? []).sorted { $0.number < $1.number }
            let first = rows[0]
            return DecisionGroup(
                sessionId: first.sessionId, sessionTitle: first.sessionTitle, taskName: first.taskName,
                reportId: first.reportId, reportTitle: first.reportTitle, decisions: rows)
        }
        let blocking = built.filter(\.blocks)
        let rest = built.filter { !$0.blocks }
        return blocking + rest
    }

    /// Moves every open decision of `sessionId` that no report holds into `target`, a session that
    /// was just made for them. A decision answered or moved meanwhile is refused by the server and
    /// counted in `refused`; the others carry on.
    public func takeOpenDecisions(from sessionId: String, into target: String) async -> TakeSummary {
        let numbers = decisions(forSession: sessionId).filter { $0.reportId == nil }.map(\.number)
        var summary = TakeSummary(moved: 0, refused: 0)
        for number in numbers {
            do {
                _ = try await api.takeDecision(sessionId: sessionId, number: number, into: target)
                summary.moved += 1
            } catch {
                summary.refused += 1
            }
        }
        await refresh()
        return summary
    }

    /// How many decisions the group's report holds in any state, once its session's listing has
    /// been read; `nil` before that, and for a group that is not a report's.
    public func total(of group: DecisionGroup) -> Int? {
        guard let reportId = group.reportId, let listed = bySession[group.sessionId] else { return nil }
        let count = listed.filter { $0.reportId == reportId }.count
        return count > 0 ? count : nil
    }

    /// Reads the listing of each report group's session that has not been read, for ``total(of:)``.
    public func loadTotals(for groups: [DecisionGroup]) async {
        var seen = Set<String>()
        for group in groups
        where group.reportId != nil && bySession[group.sessionId] == nil && seen.insert(group.sessionId).inserted {
            await loadSession(group.sessionId)
        }
    }

    /// Best-effort: a failed read keeps what was shown until the next event or appearance. Re-reads
    /// every watched session's decisions too.
    public func refresh() async {
        guard capabilities().canOpenDecisions else { return }
        refreshSequence += 1
        let sequence = refreshSequence
        if let response = try? await api.getOpenDecisions(), sequence > appliedRefresh {
            // A slower, older read must not overwrite a newer one.
            appliedRefresh = sequence
            open = response.decisions
        }
        for sessionId in watchers.keys.sorted() {
            await loadSession(sessionId)
        }
    }

    /// Keeps one session's decisions read while a transcript of it is shown, starting with a read
    /// now. Pair every call with ``unwatch(sessionId:)``.
    public func watch(sessionId: String) async {
        watchers[sessionId, default: 0] += 1
        await loadSession(sessionId)
    }

    public func unwatch(sessionId: String) {
        let left = (watchers[sessionId] ?? 1) - 1
        watchers[sessionId] = left > 0 ? left : nil
    }

    private func loadSession(_ sessionId: String) async {
        guard capabilities().canOpenDecisions else { return }
        let sequence = (sessionSequences[sessionId] ?? 0) + 1
        sessionSequences[sessionId] = sequence
        guard let response = try? await api.getSessionDecisions(sessionId: sessionId),
            sequence > (appliedSession[sessionId] ?? 0)
        else { return }
        appliedSession[sessionId] = sequence
        bySession[sessionId] = response.decisions
    }

    // MARK: - Answers in the draft

    /// The answer the session's draft carries for `decision`: "in your message".
    public func answerInDraft(_ decision: Decision, drafts: ComposerDrafts) -> String? {
        AnswerLines.decisionAnswers(in: drafts.draftText(for: decision.sessionId))[decision.number]
    }

    /// Writes `answer` as the decision's line in its session's draft, where an earlier line for it
    /// stands or at the end; `nil` or a blank answer removes the line. Nothing is sent.
    public func write(_ answer: String?, for decision: Decision, drafts: ComposerDrafts) {
        let key = decision.sessionId
        drafts.setDraftText(
            key: key,
            text: AnswerLines.settingDecision(decision.number, answer: answer, in: drafts.draftText(for: key)))
    }

    /// A tap on an offered answer: it becomes the line, or the line goes when it already says it.
    public func choose(_ option: String, for decision: Decision, drafts: ComposerDrafts) {
        let current = answerInDraft(decision, drafts: drafts)
        write(current == option ? nil : option, for: decision, drafts: drafts)
    }

    /// Writes the recommendation for every open decision the draft does not answer yet.
    public func writeAllRecommended(_ decisions: [Decision], drafts: ComposerDrafts) {
        for decision in decisions where decision.state == .open && answerInDraft(decision, drafts: drafts) == nil {
            write(decision.recommendation, for: decision, drafts: drafts)
        }
    }

    /// Drops a decision the owner answered in the conversation instead.
    public func withdraw(_ decision: Decision) async throws {
        let withdrawn: Decision
        do {
            withdrawn = try await api.withdrawDecision(sessionId: decision.sessionId, number: decision.number)
        } catch {
            await refresh()
            throw error
        }
        open.removeAll { $0.id == decision.id }
        merge([withdrawn], intoSession: decision.sessionId)
        await refresh()
    }

    /// The session's listing with these rows in place of their earlier versions; a session never
    /// read stays unread rather than becoming one with only these.
    private func merge(_ rows: [Decision], intoSession sessionId: String) {
        guard let listed = bySession[sessionId], !rows.isEmpty else { return }
        let byNumber = Dictionary(rows.map { ($0.number, $0) }, uniquingKeysWith: { _, newer in newer })
        bySession[sessionId] = listed.map { byNumber[$0.number] ?? $0 }
    }
}

/// Open decisions shown together: one session's, or one report's.
public struct DecisionGroup: Sendable, Equatable, Identifiable {
    public let sessionId: String
    public let sessionTitle: String?
    /// The scheduled task the session belongs to.
    public let taskName: String?
    /// The report whose page holds these decisions.
    public let reportId: String?
    public let reportTitle: String?
    public let decisions: [Decision]

    public init(
        sessionId: String, sessionTitle: String?, taskName: String? = nil, reportId: String? = nil,
        reportTitle: String? = nil, decisions: [Decision]
    ) {
        self.sessionId = sessionId
        self.sessionTitle = sessionTitle
        self.taskName = taskName
        self.reportId = reportId
        self.reportTitle = reportTitle
        self.decisions = decisions
    }

    public var id: String { reportId.map { "report:\($0)" } ?? sessionId }

    /// A report's line: "9 of 14 open" once the report's total is known, else "9 open".
    public func openLine(total: Int?) -> String {
        guard let total else { return "\(decisions.count) open" }
        return "\(decisions.count) of \(max(total, decisions.count)) open"
    }

    public var blocks: Bool { decisions.contains(where: \.blocks) }
    /// What the group's head names: the report, else the scheduled task, else the session.
    public var title: String { reportTitle ?? taskName ?? sessionTitle ?? "Untitled session" }
}

/// What moving a session's open decisions into a new session did.
public struct TakeSummary: Equatable, Sendable {
    public var moved: Int
    public var refused: Int
}
