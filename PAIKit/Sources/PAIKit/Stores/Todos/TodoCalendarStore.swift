import Foundation
import Observation

/// The Calendar section of Todos' settings: what the server holds (`answer`), the connect steps
/// (`wizard`), and the questions asked before something is removed (`undoPlan`,
/// `disconnectPlan`). The initializer only sets state; nothing is asked until `connect(_:)`.
///
/// A password is handed to the request and dropped: no property here holds one, and a failure
/// carries the server's sentence, never the request.
@MainActor
@Observable
public final class TodoCalendarStore {
    public enum Load: Equatable, Sendable {
        case idle, loading, ready
        case failed(String)
    }

    /// Which calendar step 2 has picked.
    public enum Pick: Equatable, Sendable {
        case new
        case existing(String)
    }

    public enum Step: Equatable, Sendable {
        case account, calendar, scope, preview
    }

    /// The connect steps: account, calendar, what goes in, the preview that must be read.
    public struct Wizard: Equatable, Sendable {
        public var step: Step = .account
        public var account: TodoCalendarAccount?
        public var calendars: [TodoCalendarChoice] = []
        public var pick: Pick = .new
        public var newName = "Todos"
        /// Said after step 2 made a calendar.
        public var createdNote: String?
        public var calendar: TodoCalendarChoice?
        public var listId: String
        /// Empty for no tag.
        public var tag = ""
        public var options = TodoCalendarOptions()
        public var link: TodoCalendarLink?
        public var preview: TodoCalendarPreview?
        public var existing = TodoCalendarExisting.leave
        public var besideOther = false
        public var problem: String?
        /// The preview changed under the person: it says so beside the new one.
        public var stale = false
        public var busy = false

        /// A start needs another connection's events to be accepted on purpose.
        public var canStart: Bool {
            guard let preview, !busy else { return false }
            return preview.otherConnection == nil || besideOther
        }
    }

    /// What "Undo since" would take back, shown before it does.
    public struct UndoPlan: Equatable, Sendable {
        public let linkId: String
        public let sinceSeq: Int
        public let changes: Int
        public let todos: Int
        public let removesTodos: Int
    }

    /// What a disconnect would do, shown before it does.
    public struct DisconnectPlan: Equatable, Sendable {
        public let linkId: String
        public let removeEvents: Bool
        public let events: Int
    }

    public private(set) var load = Load.idle
    public private(set) var answer: TodoCalendarAnswer?
    public private(set) var wizard: Wizard?
    public private(set) var activity: [String: [TodoCalendarActivityLine]] = [:]
    /// A preview that replaced a held link's, after a resolve found it stale.
    public private(set) var previews: [String: TodoCalendarPreview] = [:]
    public private(set) var undoPlan: UndoPlan?
    public private(set) var disconnectPlan: DisconnectPlan?
    /// What the last action said that the person should read ("A sync is running").
    public private(set) var notice: String?
    /// The last refusal of an action on a link, by link id; the wizard keeps its own.
    public private(set) var problems: [String: String] = [:]
    /// Link ids with an action in flight.
    public private(set) var working: Set<String> = []

    @ObservationIgnored private var backend: (any TodosCalendarBackend)?
    @ObservationIgnored private let makeId: @Sendable () -> String

    /// Undoes one activity line's change through Todos' own undo, which merges the todo it
    /// touched; set by the screen.
    @ObservationIgnored public var undoChange: (@MainActor (String) async -> TodosUndoOutcome)?
    /// Called after the calendar changed todos (an undo since): Todos reads the feed again.
    @ObservationIgnored public var todosChanged: (@MainActor () async -> Void)?
    /// Called after every read of the section: `/me` carries the attention mark.
    @ObservationIgnored public var attentionMayHaveChanged: (@MainActor () async -> Void)?

    public init(makeId: @escaping @Sendable () -> String = { TodosStore.uuidv7() }) {
        self.makeId = makeId
    }

    public func connect(_ backend: any TodosCalendarBackend) {
        self.backend = backend
    }

    public var isConnected: Bool { backend != nil }

    public func link(_ id: String) -> TodoCalendarLink? { answer?.links.first { $0.id == id } }

    public func account(_ id: String) -> TodoCalendarAccount? { answer?.accounts.first { $0.id == id } }

    /// The preview a held link shows: a newer one a resolve brought, else the one it stopped on.
    public func heldPreview(of link: TodoCalendarLink) -> TodoCalendarPreview? {
        previews[link.id] ?? link.hold?.preview
    }

    /// Whether anything in the section needs the person: a link that stopped or does not work, an
    /// account whose sign-in was refused, a held pair.
    public var needsAttention: Bool {
        guard let answer else { return false }
        if answer.accounts.contains(where: { $0.state == .signInRefused }) { return true }
        return answer.links.contains { link in
            switch link.state {
            case .held, .broken: true
            default: !link.heldPairs.isEmpty
            }
        }
    }

    // MARK: - Reading

    public func reload() async {
        guard let backend else { return }
        if answer == nil { load = .loading }
        do {
            answer = try await backend.calendarRead()
            load = .ready
        } catch {
            if answer == nil { load = .failed(TodoCalendarProblem.of(error).message) }
        }
        await attentionMayHaveChanged?()
    }

    /// While a link is closing (its events being deleted 50 at a time) reads the section again
    /// every `interval` seconds, so the count goes down; ends with the closing, or the task.
    public func followClosing(
        interval: TimeInterval = 5,
        sleep: (TimeInterval) async -> Void = {
            _ = try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000))
        }
    ) async {
        while !Task.isCancelled, answer?.links.contains(where: { $0.state == .closing }) == true {
            await sleep(interval)
            if Task.isCancelled { return }
            await reload()
        }
    }

    // MARK: - Connecting

    public func beginConnect(defaultList: String) {
        wizard = Wizard(listId: defaultList)
    }

    /// Another calendar of an account that is already signed in: starts at step 2.
    public func beginConnect(account: TodoCalendarAccount, defaultList: String) async {
        var next = Wizard(listId: defaultList)
        next.account = account
        wizard = next
        await readCalendars()
    }

    /// A link left in `preview` (the app closed before it started): back to step 4 with a fresh
    /// preview of it.
    public func resumeConnect(_ link: TodoCalendarLink) async {
        guard let backend, let account = account(link.accountId) else { return }
        var next = Wizard(listId: link.listId)
        next.account = account
        next.link = link
        next.step = .preview
        next.busy = true
        wizard = next
        do {
            wizard?.preview = try await backend.calendarPreview(linkId: link.id)
        } catch {
            wizard?.problem = TodoCalendarProblem.of(error).message
        }
        wizard?.busy = false
    }

    /// Leaves the connect steps. A link made for the preview is removed again; nothing was
    /// started, so nothing else changes.
    public func cancelConnect() async {
        let made = wizard?.link
        wizard = nil
        if let made, let backend {
            _ = try? await backend.calendarDisconnect(linkId: made.id, removeEvents: false, dryRun: false)
            await reload()
        }
    }

    /// Step 1. The password goes into the request and no further.
    public func signIn(address: String, username: String, password: String, label: String? = nil) async {
        guard let backend, wizard != nil, wizard?.busy != true else { return }
        wizard?.busy = true
        wizard?.problem = nil
        let request = TodoCalendarAccountRequest(
            url: address.trimmingCharacters(in: .whitespacesAndNewlines),
            username: username.trimmingCharacters(in: .whitespacesAndNewlines), password: password,
            label: label.flatMap { $0.isEmpty ? nil : $0 })
        do {
            let account = try await backend.calendarSignIn(request)
            wizard?.account = account
            await readCalendars()
        } catch {
            wizard?.problem = TodoCalendarProblem.of(error).message
        }
        wizard?.busy = false
    }

    /// Step 2's list, with "create a new calendar" preselected.
    private func readCalendars() async {
        guard let backend, let account = wizard?.account else { return }
        wizard?.busy = true
        do {
            let calendars = try await backend.calendarCalendars(accountId: account.id).calendars
            wizard?.calendars = calendars
            wizard?.step = .calendar
            wizard?.pick = .new
        } catch {
            wizard?.problem = TodoCalendarProblem.of(error).message
        }
        wizard?.busy = false
    }

    public func pickCalendar(_ pick: Pick) {
        wizard?.pick = pick
    }

    /// Step 2 to 3: a new calendar is made now and the person is told so.
    public func continueFromCalendar() async {
        guard let backend, let account = wizard?.account, let current = wizard, !current.busy else { return }
        wizard?.busy = true
        wizard?.problem = nil
        do {
            switch current.pick {
            case .new:
                let name = current.newName.trimmingCharacters(in: .whitespacesAndNewlines)
                let made = try await backend.calendarCreateCalendar(accountId: account.id, name: name)
                wizard?.calendar = made
                wizard?.calendars.append(made)
                wizard?.pick = .existing(made.url)
                wizard?.createdNote = "An empty calendar “\(made.name)” was created."
            case .existing(let url):
                wizard?.calendar = current.calendars.first { $0.url == url }
                wizard?.createdNote = nil
            }
            wizard?.step = .scope
        } catch {
            wizard?.problem = TodoCalendarProblem.of(error).message
        }
        wizard?.busy = false
    }

    public func setScope(listId: String? = nil, tag: String? = nil, options: TodoCalendarOptions? = nil) {
        if let listId { wizard?.listId = listId }
        if let tag { wizard?.tag = tag }
        if let options { wizard?.options = options }
    }

    /// Step 3 to 4: the link is made in `preview` (nothing is written to either side) and its
    /// preview read.
    public func continueFromScope() async {
        guard let backend, let current = wizard, let account = current.account, let calendar = current.calendar,
            !current.busy
        else { return }
        wizard?.busy = true
        wizard?.problem = nil
        do {
            let tag = current.tag.trimmingCharacters(in: .whitespacesAndNewlines)
            let link = try await backend.calendarCreateLink(
                TodoCalendarLinkRequest(
                    accountId: account.id, calendarUrl: calendar.url, list: current.listId,
                    tag: tag.isEmpty ? nil : tag, options: current.options))
            wizard?.link = link
            wizard?.preview = try await backend.calendarPreview(linkId: link.id)
            wizard?.stale = false
            wizard?.step = .preview
        } catch {
            wizard?.problem = TodoCalendarProblem.of(error).message
        }
        wizard?.busy = false
    }

    /// Back from the preview: its link is removed (the list and tag cannot change on a link) and
    /// step 2 reads the account's calendars again.
    public func backFromPreview() async {
        guard let backend, let link = wizard?.link else { return }
        wizard?.busy = true
        _ = try? await backend.calendarDisconnect(linkId: link.id, removeEvents: false, dryRun: false)
        wizard?.link = nil
        wizard?.preview = nil
        wizard?.besideOther = false
        await readCalendars()
    }

    public func backToCalendars() {
        wizard?.step = .calendar
        wizard?.problem = nil
    }

    public func backToAccount() {
        wizard?.step = .account
        wizard?.problem = nil
    }

    public func setNewName(_ name: String) { wizard?.newName = name }

    public func chooseExisting(_ existing: TodoCalendarExisting) { wizard?.existing = existing }

    public func chooseBesideOther(_ on: Bool) { wizard?.besideOther = on }

    /// The preview again, as the calendar and Todos are now.
    public func refreshPreview() async {
        guard let backend, let link = wizard?.link, wizard?.busy != true else { return }
        wizard?.busy = true
        do {
            wizard?.preview = try await backend.calendarPreview(linkId: link.id)
            wizard?.stale = false
            wizard?.problem = nil
        } catch {
            wizard?.problem = TodoCalendarProblem.of(error).message
        }
        wizard?.busy = false
    }

    /// Step 4's "Start syncing". A preview the server found stale is replaced by the new one and
    /// nothing starts.
    public func start() async {
        guard let backend, let current = wizard, let link = current.link, let preview = current.preview,
            current.canStart
        else { return }
        wizard?.busy = true
        wizard?.problem = nil
        do {
            _ = try await backend.calendarStart(
                linkId: link.id,
                TodoCalendarStartRequest(
                    previewId: preview.id, existing: current.existing, besideOther: current.besideOther))
            wizard = nil
            await reload()
        } catch {
            let problem = TodoCalendarProblem.of(error)
            if problem.code == "preview_stale", let fresh = problem.preview {
                wizard?.preview = fresh
                wizard?.stale = true
                wizard?.besideOther = false
            } else {
                wizard?.problem = problem.message
            }
            wizard?.busy = false
        }
    }

    // MARK: - A connected link

    public func setPassword(accountId: String, password: String) async -> Bool {
        guard let backend else { return false }
        working.insert(accountId)
        defer { working.remove(accountId) }
        problems[accountId] = nil
        do {
            _ = try await backend.calendarSetPassword(
                accountId: accountId, TodoCalendarPasswordRequest(password: password))
            await reload()
            return true
        } catch {
            problems[accountId] = TodoCalendarProblem.of(error).message
            return false
        }
    }

    public func setPaused(_ link: TodoCalendarLink, paused: Bool) async {
        guard let backend else { return }
        await act(on: link.id) {
            self.replace(try await backend.calendarPatchLink(id: link.id, paused: paused))
        }
    }

    public func syncNow(_ link: TodoCalendarLink) async {
        guard let backend else { return }
        await act(on: link.id) {
            let done = try await backend.calendarSync(linkId: link.id)
            self.replace(done.link)
            switch done.status {
            case .busy: self.notice = "A sync is running. Its changes follow in a moment."
            case .failed: self.notice = "The sync could not finish\(done.link.lastError.map { ": \($0)" } ?? "")."
            default: self.notice = nil
            }
        }
        await reload()
    }

    /// Apply the stopped pass, or keep the todos and put the calendar back. A preview that went
    /// stale is replaced and nothing is applied.
    public func resolve(_ link: TodoCalendarLink, action: TodoCalendarResolveAction) async {
        guard let backend else { return }
        await act(on: link.id) {
            let id: String
            if let known = self.heldPreview(of: link)?.id {
                id = known
            } else {
                id = try await backend.calendarPreview(linkId: link.id).id
            }
            do {
                let done = try await backend.calendarResolve(
                    linkId: link.id, TodoCalendarResolveRequest(previewId: id, action: action, pairs: nil))
                self.replace(done.link)
                self.previews[link.id] = nil
            } catch {
                let problem = TodoCalendarProblem.of(error)
                guard problem.code == "preview_stale", let fresh = problem.preview else { throw error }
                self.previews[link.id] = fresh
                self.problems[link.id] = problem.message
            }
        }
        await reload()
        if action == .apply { await todosChanged?() }
    }

    /// "Make a todo" for one left-alone event, or lifting one held pair.
    public func resolvePair(_ link: TodoCalendarLink, uid: String) async {
        guard let backend else { return }
        await act(on: link.id) {
            let fresh = try await backend.calendarPreview(linkId: link.id)
            let done = try await backend.calendarResolve(
                linkId: link.id, TodoCalendarResolveRequest(previewId: fresh.id, action: .apply, pairs: [uid]))
            self.replace(done.link)
        }
        await reload()
        await todosChanged?()
    }

    // MARK: - Activity and undo

    public func loadActivity(_ link: TodoCalendarLink, limit: Int = 100) async {
        guard let backend else { return }
        do {
            activity[link.id] = try await backend.calendarActivity(linkId: link.id, limit: limit).lines
        } catch {
            problems[link.id] = TodoCalendarProblem.of(error).message
        }
    }

    /// Undo of one line: its one todo's change, through Todos' own undo.
    public func undoLine(_ link: TodoCalendarLink, _ line: TodoCalendarActivityLine) async {
        guard let changeId = line.changeId, let undoChange else { return }
        problems[link.id] = nil
        switch await undoChange(changeId) {
        case .undone: notice = nil
        case .nothingToUndo: problems[link.id] = "There is nothing left to undo for that line."
        case .refused(let message): problems[link.id] = message
        case .failed: problems[link.id] = "No connection to the server. Nothing was changed."
        }
        await loadActivity(link)
    }

    /// "Undo since…": asks the server what it would take back and keeps the answer for the
    /// confirmation. Nothing is changed.
    public func planUndo(_ link: TodoCalendarLink, since line: TodoCalendarActivityLine) async {
        guard let backend, let seq = line.seqBefore else { return }
        await act(on: link.id) {
            let counts = try await backend.calendarUndo(
                linkId: link.id, TodoCalendarUndoRequest(sinceSeq: seq, dryRun: true, changeId: nil))
            self.undoPlan = UndoPlan(
                linkId: link.id, sinceSeq: seq, changes: counts.changes, todos: counts.todos,
                removesTodos: counts.removesTodos)
        }
    }

    public func cancelUndo() { undoPlan = nil }

    /// Takes the plan the dialog showed (a dialog clears `undoPlan` as it closes, before this runs).
    public func confirmUndo(_ plan: UndoPlan) async {
        undoPlan = nil
        guard let backend, let link = link(plan.linkId) else { return }
        await act(on: link.id) {
            _ = try await backend.calendarUndo(
                linkId: link.id,
                TodoCalendarUndoRequest(sinceSeq: plan.sinceSeq, dryRun: false, changeId: self.makeId()))
        }
        await loadActivity(link)
        await reload()
        await todosChanged?()
    }

    // MARK: - Disconnect

    /// Counts what a disconnect would remove; the dialog shows them before anything happens.
    public func planDisconnect(_ link: TodoCalendarLink, removeEvents: Bool) async {
        guard let backend else { return }
        await act(on: link.id) {
            let counted = try await backend.calendarDisconnect(
                linkId: link.id, removeEvents: removeEvents, dryRun: true)
            self.disconnectPlan = DisconnectPlan(linkId: link.id, removeEvents: removeEvents, events: counted.events)
        }
    }

    public func cancelDisconnect() { disconnectPlan = nil }

    public func confirmDisconnect(_ plan: DisconnectPlan) async {
        disconnectPlan = nil
        guard let backend else { return }
        await act(on: plan.linkId) {
            _ = try await backend.calendarDisconnect(
                linkId: plan.linkId, removeEvents: plan.removeEvents, dryRun: false)
        }
        await reload()
    }

    // MARK: - Helpers

    /// One action on a link: marks it working, clears its refusal, and keeps the next one's.
    private func act(on id: String, _ body: () async throws -> Void) async {
        working.insert(id)
        problems[id] = nil
        do {
            try await body()
        } catch {
            problems[id] = TodoCalendarProblem.of(error).message
        }
        working.remove(id)
    }

    private func replace(_ link: TodoCalendarLink) {
        guard let current = answer else { return }
        var links = current.links
        if let index = links.firstIndex(where: { $0.id == link.id }) { links[index] = link } else { links.append(link) }
        answer = TodoCalendarAnswer(
            accounts: current.accounts, links: links, limits: current.limits, suggestedHosts: current.suggestedHosts,
            timezone: current.timezone)
    }
}
