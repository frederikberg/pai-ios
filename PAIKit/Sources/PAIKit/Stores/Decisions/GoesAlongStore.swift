import Foundation
import Observation

public protocol GoesAlongApiClient: Sendable {
    func listSlotReports() async throws -> DynamicReportsResponse
    func transferDynamicReport(id: String, to target: TransferTarget) async throws -> DynamicReport
    func transferOpenItem(id: String, to target: TransferTarget) async throws -> OpenItem
    func reopenOpenItem(id: String) async throws -> OpenItem
}

extension PaiApiClient: GoesAlongApiClient {}

/// One thing that goes along: a report with everything in it, or a question of no report.
public enum GoesAlongThing: Hashable, Sendable {
    case report(String)
    case item(String)

    public var id: String {
        switch self {
        case .report(let id), .item(let id): id
        }
    }
}

/// Why nothing was sent, in the words the composer shows.
public struct GoesAlongFailure: Error, Equatable {
    public let message: String

    public init(message: String) {
        self.message = message
    }
}

/// What goes along with the first message of the next new session: the reports and the free
/// questions the person put there (the server's slot, `owner=new`). Nothing arrives there by itself,
/// everything there is on screen with a button that takes it off, and Undo puts it back with its
/// answer lines. Swift port of the web's `goesAlong.ts`.
@MainActor
@Observable
public final class GoesAlongStore {
    /// How long a toast with Undo stays.
    public static let undoWindowNanos: UInt64 = 8_000_000_000

    /// The reports the server holds in the slot.
    private var slotReports: [DynamicReport] = []
    /// Things on their way off, so they leave the screen with the press rather than with the answer.
    private var leaving: Set<String> = []

    @ObservationIgnored private let api: GoesAlongApiClient
    @ObservationIgnored private let openItems: OpenItemsStore
    @ObservationIgnored private let drafts: DraftStore
    @ObservationIgnored private let toasts: ToastCenter
    @ObservationIgnored private let offer: SessionOfferStore
    @ObservationIgnored private let capabilities: @MainActor () -> Capabilities
    @ObservationIgnored private let awaitKnown: @MainActor () async -> Void
    @ObservationIgnored private let session: @MainActor (String) -> Session?
    /// Told after a change, so a report on screen and the Reports list are read again.
    @ObservationIgnored private let onChanged: @MainActor () async -> Void
    @ObservationIgnored private let settleTimeout: Duration

    /// Reads are numbered as they start; one that lands after a later-started one's answer is stale.
    @ObservationIgnored private var readSequence = 0
    @ObservationIgnored private var readApplied = 0
    /// Changes on their way to the server: a first message sent now could overtake them.
    @ObservationIgnored private var changes: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var joining: [String: Task<Void, Error>] = [:]
    /// The folder this store put into the New Session draft, so that taking the thing off takes it
    /// out again.
    @ObservationIgnored private var carried: String?

    public init(
        api: GoesAlongApiClient, openItems: OpenItemsStore, drafts: DraftStore, toasts: ToastCenter,
        offer: SessionOfferStore, capabilities: @escaping @MainActor () -> Capabilities,
        awaitKnown: @escaping @MainActor () async -> Void,
        session: @escaping @MainActor (String) -> Session?,
        onChanged: @escaping @MainActor () async -> Void = {}, settleTimeout: Duration = .seconds(10)
    ) {
        self.api = api
        self.openItems = openItems
        self.drafts = drafts
        self.toasts = toasts
        self.offer = offer
        self.capabilities = capabilities
        self.awaitKnown = awaitKnown
        self.session = session
        self.onChanged = onChanged
        self.settleTimeout = settleTimeout
    }

    // MARK: - What goes along

    /// The space a guest's next session is filed in, the only one whose things go along; `nil` where
    /// there is no choice of one.
    private var space: String? {
        guard capabilities().isGuest else { return nil }
        if let type = draft.sessionType, type.hasPrefix("ns-") { return String(type.dropFirst(3)) }
        return offer.space?.slug
    }

    private func isHere(_ id: String, _ namespace: String?) -> Bool {
        !leaving.contains(id) && (space == nil || namespace == space)
    }

    public var reports: [DynamicReport] {
        slotReports.filter { $0.owner.kind == .new && isHere($0.id, $0.namespace) }
    }

    /// Questions and suggestions of no report.
    public var items: [OpenItem] {
        openItems.slotItems.filter { $0.state == .open && $0.report == nil && isHere($0.id, $0.namespace) }
    }

    public var things: [GoesAlongThing] {
        reports.map { .report($0.id) } + items.map { .item($0.id) }
    }

    /// The open items a report brings along.
    public func items(inReport id: String) -> [OpenItem] {
        openItems.slotItems.filter { $0.state == .open && $0.report?.id == id }
    }

    /// The second line of a report's row: what it brings and how much of it the message answers.
    public static func reportLine(_ items: [OpenItem], draft: String) -> String {
        let drafted = AnswerLines.itemAnswers(in: draft)
        let questions = items.filter { $0.kind == .decision }
        let answered = questions.filter { $0.label.map { drafted[$0] != nil } ?? false }.count
        if questions.isEmpty {
            let ideas = items.count
            if ideas == 0 { return "Report" }
            return "Report · \(ideas) \(ideas == 1 ? "suggestion" : "suggestions")"
        }
        let all = "\(questions.count) \(questions.count == 1 ? "question" : "questions")"
        return answered == 0 ? "Report · \(all)" : "Report · \(answered) of \(all) answered"
    }

    /// The second line of a free question's row.
    public static func questionLine(_ item: OpenItem, draft: String) -> String {
        var line = item.kind == .act ? "Suggestion" : "Question"
        if let from = item.cameFrom { line += " from “\(from.sessionTitle ?? "an untitled session")”" }
        if let label = item.label, AnswerLines.itemAnswers(in: draft)[label] != nil { line += " · answered" }
        return line
    }

    /// Whether a message is being put together with these: something is on it, is on its way to it,
    /// or the folder it brought is in the draft.
    public var holdsSomething: Bool {
        !things.isEmpty || !changes.isEmpty || (carried != nil && draft.workingDir == carried)
    }

    /// Reads the slot again. Best-effort: a failed read keeps what was shown.
    public func refresh() async {
        await awaitKnown()
        guard capabilities().canOpenReports else { return }
        readSequence += 1
        let mine = readSequence
        guard let response = try? await api.listSlotReports(), mine > readApplied else { return }
        readApplied = mine
        slotReports = response.reports
    }

    private func reread() async {
        Task { [onChanged] in await onChanged() }
        await refresh()
        await openItems.refresh()
    }

    // MARK: - Sending

    private var draft: DraftEntry { drafts.draft(for: DraftKey.newSession) }

    private func tracked(_ change: Task<Void, Never>) {
        let id = UUID()
        changes[id] = change
        Task {
            await change.value
            changes[id] = nil
        }
    }

    /// Returns once what goes along is on the server as the screen shows it. `join`, when given, is a
    /// change the message cannot go without. Throws what the composer then says when that was
    /// refused, or when nothing answers within the time allowed.
    public func settled(requiring join: Task<Void, Error>? = nil) async throws {
        let pending = Array(changes.values)
        if join == nil && pending.isEmpty { return }
        let timeout = settleTimeout
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            var waiting: CheckedContinuation<Void, Error>? = continuation
            let limit = Task {
                try? await Task.sleep(for: timeout)
                guard !Task.isCancelled else { return }
                waiting?.resume(
                    throwing: GoesAlongFailure(
                        message: "The server does not answer, so nothing was sent. Your text is still here."))
                waiting = nil
            }
            Task {
                var failure: Error?
                for change in pending { await change.value }
                do { try await join?.value } catch { failure = error }
                limit.cancel()
                if let failure { waiting?.resume(throwing: failure) } else { waiting?.resume() }
                waiting = nil
            }
        }
    }

    // MARK: - Putting a report on the message

    /// The report goes along with the next new session's first message. One request however often it
    /// is asked while it runs.
    @discardableResult
    public func join(id: String, namespace: String?, writerSessionId: String?) -> Task<Void, Error> {
        if let running = joining[id] { return running }
        carryFolder(from: writerSessionId)
        startInSpace(namespace)
        let join = Task { [api] in
            defer { joining[id] = nil }
            do {
                _ = try await api.transferDynamicReport(id: id, to: .newSession)
            } catch {
                dropCarriedFolder()
                let why = Self.reason(error).map { " (\($0))" } ?? ""
                throw GoesAlongFailure(
                    message: "The report could not be added to your message\(why). Nothing was sent.")
            }
            await reread()
        }
        joining[id] = join
        tracked(Task { _ = try? await join.value })
        return join
    }

    @discardableResult
    public func join(_ report: DynamicReport) -> Task<Void, Error> {
        join(id: report.id, namespace: report.namespace, writerSessionId: report.writerSessionId)
    }

    private static func reason(_ error: Error) -> String? {
        guard let error = error as? PaiError else { return nil }
        if case .transport = error { return "no connection" }
        return error.userMessage
    }

    /// A new session starts in the folder of the session the thing came from, unless the New Session
    /// draft already holds text or a choice of the person's own. A closed environment's folder is not
    /// theirs to start in, a namespace session's folder comes with its type, and a folder of another
    /// machine means nothing on the one New Session opens on.
    public func carryFolder(from sessionId: String?) {
        guard let from = sessionId.flatMap({ session($0) }), let folder = from.workingDir else { return }
        guard from.closedWorld != true, from.namespace == nil,
            (from.agent ?? MachineStore.defaultMachineSlug) == MachineStore.defaultMachineSlug
        else { return }
        let entry = draft
        if !entry.text.isEmpty || entry.workingDir != nil { return }
        if let type = entry.sessionType, type != CreateSessionStore.preselectedSessionTypeId { return }
        carried = folder
        drafts.selectWorkingDir(folder)
    }

    private func dropCarriedFolder() {
        if let carried, draft.workingDir == carried { drafts.selectWorkingDir(nil) }
        carried = nil
    }

    /// A guest's new session is filed in one of their spaces, and only that space's things go along
    /// with it: the report's space is the one it starts in.
    private func startInSpace(_ namespace: String?) {
        guard let namespace, offer.guestTypes?.contains(where: { $0.id == "ns-\(namespace)" }) == true else { return }
        if draft.sessionType == CreateSessionStore.ultrafastSessionTypeId {
            offer.choose(space: namespace)
        } else if draft.sessionType != "ns-\(namespace)" {
            drafts.selectSessionType("ns-\(namespace)")
        }
    }

    // MARK: - Taking off

    /// What ``takeOff(_:to:)`` did: how to put it back, and how much of it closed because its session
    /// is gone.
    public struct TakenOff: Sendable {
        public let dismissed: Int
        public let undo: @MainActor @Sendable () async -> Void
    }

    /// Takes things off the message: a report then rests in no session, a question is back in the
    /// session it came from (or both go where `target` says), and their answer lines leave the
    /// message with the press. `nil` when the server took none; what it refused is back on the screen
    /// and in the text, with a toast.
    public func takeOff(_ things: [GoesAlongThing], to target: TransferTarget = .nobody) async -> TakenOff? {
        let work = Task { await takeOffNow(things, to: target) }
        tracked(Task { _ = await work.value })
        return await work.value
    }

    /// The labels of what a thing brings, by item id.
    private func labels(of thing: GoesAlongThing) -> [String: String] {
        let items = openItems.slotItems.filter { item in
            switch thing {
            case .report(let id): item.report?.id == id
            case .item(let id): item.id == id
            }
        }
        return Dictionary(uniqueKeysWithValues: items.compactMap { item in item.label.map { (item.id, $0) } })
    }

    private func setMessage(_ text: String) {
        if text != draft.text { drafts.setDraftText(key: DraftKey.newSession, text: text) }
    }

    private func takeOffNow(_ things: [GoesAlongThing], to target: TransferTarget) async -> TakenOff? {
        let before = draft.text
        let lines = AnswerLines.itemAnswers(in: before)
        let brought = Dictionary(uniqueKeysWithValues: things.map { ($0, labels(of: $0)) })
        let leavingLabels = Set(brought.values.flatMap(\.values))
        setMessage(AnswerLines.removing(leavingLabels, from: before))
        let after = draft.text
        leaving.formUnion(things.map(\.id))

        var done: [GoesAlongThing] = []
        var reopen: Set<GoesAlongThing> = []
        var refusal: String?
        // One after the other: Undo gives the numbers out in the same order.
        for thing in things {
            do {
                switch thing {
                case .report(let id): _ = try await api.transferDynamicReport(id: id, to: target)
                case .item(let id):
                    if try await api.transferOpenItem(id: id, to: target).state == .dismissed { reopen.insert(thing) }
                }
                done.append(thing)
            } catch {
                if refusal == nil { refusal = (error as? PaiError)?.userMessage ?? "the server did not answer" }
            }
        }

        // The lines of `back` in the message again, under the labels their items have now.
        let restore: @MainActor @Sendable ([GoesAlongThing]) -> Void = { [weak self] back in
            guard let self else { return }
            let now = Dictionary(
                uniqueKeysWithValues: openItems.items.compactMap { item in item.label.map { (item.id, $0) } })
            var renamed: [String: String] = [:]
            var inOrder: [(old: String, new: String)] = []
            for thing in back {
                for (id, old) in brought[thing] ?? [:] {
                    guard let new = now[id] else { continue }
                    renamed[old] = new
                    inOrder.append((old, new))
                }
            }
            if draft.text == after && back.count == things.count {
                setMessage(AnswerLines.renaming(renamed, in: before))
                return
            }
            var text = draft.text
            for pair in inOrder.sorted(by: { $0.new.localizedStandardCompare($1.new) == .orderedAscending }) {
                guard let answer = lines[pair.old] else { continue }
                text = AnswerLines.settingItem(pair.new, answer: answer, in: text)
            }
            setMessage(text)
        }

        if done.count < things.count {
            restore(things.filter { !done.contains($0) })
            toasts.show("Not taken off: \(refusal ?? "")", kind: .error)
        }
        let folder = carried
        if !done.isEmpty { dropCarriedFolder() }
        await reread()
        leaving.subtract(things.map(\.id))
        if done.isEmpty { return nil }

        let undo: @MainActor @Sendable () async -> Void = { [weak self] in
            guard let self else { return }
            let work = Task {
                await putBack(done, reopening: reopen, folder: folder)
                restore(done)
            }
            tracked(work)
            await work.value
        }
        return TakenOff(dismissed: reopen.count, undo: undo)
    }

    private func putBack(_ done: [GoesAlongThing], reopening: Set<GoesAlongThing>, folder: String?) async {
        do {
            for thing in done {
                if reopening.contains(thing) { _ = try await api.reopenOpenItem(id: thing.id) }
                switch thing {
                case .report(let id): _ = try await api.transferDynamicReport(id: id, to: .newSession)
                case .item(let id): _ = try await api.transferOpenItem(id: id, to: .newSession)
                }
            }
            if let folder, draft.workingDir == nil {
                carried = folder
                drafts.selectWorkingDir(folder)
            }
        } catch {
            toasts.show((error as? PaiError)?.userMessage ?? "Could not undo", kind: .error)
        }
        await reread()
    }

    /// ``takeOff(_:to:)`` with the toast that offers Undo; `movedTo` names where they went instead.
    public func takeOffWithUndo(
        _ things: [GoesAlongThing], to target: TransferTarget = .nobody, movedTo name: String? = nil
    ) async {
        guard let taken = await takeOff(things, to: target) else { return }
        let text =
            name.map { "Moved to \($0)" }
            ?? (taken.dismissed > 0 ? "Taken off. Its session is gone, so it was dismissed" : "Taken off")
        let undo = taken.undo
        toasts.show(
            text, action: ToastMessage.Action(label: "Undo") { Task { await undo() } },
            lifetimeNanos: Self.undoWindowNanos)
    }
}
