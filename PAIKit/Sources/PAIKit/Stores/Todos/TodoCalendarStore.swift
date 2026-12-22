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
        /// The calendar step 2 made, which the step lists as made a moment ago.
        public var made: TodoCalendarChoice?
        public var link: TodoCalendarLink?
        public var preview: TodoCalendarPreview?
        public var existing = TodoCalendarExisting.leave
        /// The most events from before the start any preview offered to make todos of: the choice
        /// stays on screen once offered, also when the preview drawn for it has nothing left to import.
        public var offered = 0
        public var besideOther = false
        public var problem: String?
        /// The preview changed under the person: it says so beside the new one.
        public var stale: Stale?
        /// Counts every stale answer to a start, so a screen can bring the new preview into view.
        public var staleAnswers = 0
        public var busy = false
        /// Counts every refused or failed sign-in, so a screen can answer each one.
        public var signInFailures = 0
        /// The last failed sign-in was the password: it is typed again, the rest is kept.
        public var passwordRefused = false
        /// Step 2: the server refuses the account's stored password; the screen asks for it again.
        public var needsPassword = false

        /// The calendar to preselect at step 2: the one that still holds the most events of the
        /// person's todos from an earlier connection, when one can be synced. Connecting it again
        /// pairs them, so no todo appears twice.
        public var earlier: TodoCalendarChoice? {
            calendars.filter { !$0.linked && !$0.tooLarge && $0.writable && $0.holdsEvents && $0.todoEvents > 0 }
                .max { $0.todoEvents < $1.todoEvents }
        }

        /// The calendar the link reads, from step 2's pick or, when step 3 is reopened from the
        /// preview, from the link itself.
        public var calendarName: String { calendar?.name ?? link?.calendarName ?? "" }
        public var calendarUrl: String? { calendar?.url ?? link?.calendarUrl }

        /// Step 3 reopened from the preview: the link exists and keeps its choices unless they change.
        public var revising: Bool { link != nil }

        /// A start needs another connection's events to be accepted on purpose.
        public var canStart: Bool {
            guard let preview, !busy else { return false }
            return preview.otherConnection == nil || besideOther
        }
    }

    /// Why the preview shown is not the one the person read before pressing start.
    public enum Stale: Equatable, Sendable {
        /// The calendar or the todos moved.
        case moved
        /// Only the todos the person's own choice makes were added.
        case chosen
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
    /// Where a note is drawn: beside the thing the press was on, so an answer is never a screen
    /// away from the control that asked.
    public enum NoteSpot: Hashable, Sendable {
        /// Sync now: a sync was queued or could not finish.
        case sync(String)
        /// Make a todo: whether one was made.
        case madeTodo(String)
        /// Make a todo: the request failed outright.
        case madeTodoRefused(String)
        /// Undo on an activity line.
        case activity(String)
        /// A new password was saved.
        case account(String)
    }

    /// What the last action said that the person should read, by where it belongs.
    public private(set) var notes: [NoteSpot: String] = [:]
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
            default: !link.heldPairs.isEmpty || link.stalledSince != nil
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

    /// Keeps the section current while it is on screen: reads it again every `interval` seconds,
    /// every `closingInterval` while a link is removing its events (so the count goes down), and
    /// not while the connect steps are open. Ends with the task.
    public func follow(
        interval: TimeInterval = 20, closingInterval: TimeInterval = 5,
        sleep: (TimeInterval) async -> Void = {
            _ = try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000))
        }
    ) async {
        while !Task.isCancelled {
            let closing = answer?.links.contains(where: { $0.state == .closing }) == true
            await sleep(closing ? closingInterval : interval)
            if Task.isCancelled { return }
            if wizard == nil { await reload() }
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
            show(try await backend.calendarPreview(linkId: link.id, existing: .leave, pairs: nil))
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
            // The account is stored now: the section reads it, so Back finds it among the accounts.
            await reload()
            await readCalendars()
        } catch {
            let problem = TodoCalendarProblem.of(error)
            wizard?.problem = problem.message
            wizard?.passwordRefused = problem.isRefusedSignIn
            wizard?.signInFailures += 1
        }
        wizard?.busy = false
    }

    /// Step 2 with an account that is already signed in.
    public func chooseAccount(_ account: TodoCalendarAccount) async {
        guard wizard?.busy != true else { return }
        wizard?.account = account
        wizard?.problem = nil
        await readCalendars()
    }

    /// Step 2's list, with the calendar an earlier connection left events in preselected, else
    /// "create a new calendar". A stored password the server now
    /// refuses is asked for in place (`needsPassword`), and the list is read again once it is saved.
    private func readCalendars() async {
        guard let backend, let account = wizard?.account else { return }
        wizard?.busy = true
        wizard?.needsPassword = false
        do {
            let calendars = try await backend.calendarCalendars(accountId: account.id).calendars
            wizard?.calendars = calendars
            wizard?.step = .calendar
            let earlier = wizard?.earlier
            wizard?.pick = earlier.map { .existing($0.url) } ?? .new
            if wizard?.made == nil {
                wizard?.newName = TodoCalendarWords.newCalendarName(taken: calendars.map(\.name))
            }
        } catch {
            let problem = TodoCalendarProblem.of(error)
            if problem.isRefusedSignIn {
                wizard?.needsPassword = true
                wizard?.step = .calendar
            } else {
                wizard?.problem = problem.message
            }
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
                wizard?.made = made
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
    /// preview read. Reached again from the preview, the same list and tag keep their link and
    /// only its options change; another list or tag replaces it with a new one. `knownTags` are the
    /// chosen list's tags: a typed tag is sent in the list's spelling, and one it lacks is refused here.
    public func continueFromScope(knownTags: [String]) async {
        guard let backend, let current = wizard, let account = current.account, let url = current.calendarUrl,
            !current.busy
        else { return }
        let typed = current.tag.trimmingCharacters(in: .whitespacesAndNewlines)
        let tag = TodoCalendarTag.match(typed, in: knownTags)
        if TodoCalendarTag.isUnknown(typed, in: knownTags) {
            wizard?.problem = TodoCalendarProblem.sentence(code: "bad_request", field: "tag", server: "")
            return
        }
        wizard?.busy = true
        wizard?.problem = nil
        do {
            let link: TodoCalendarLink
            if let old = current.link, old.listId == current.listId, old.tag == tag, old.calendarUrl == url {
                link = try await backend.calendarPatchLink(id: old.id, TodoCalendarLinkPatch(options: current.options))
            } else {
                if let old = current.link {
                    _ = try await backend.calendarDisconnect(linkId: old.id, removeEvents: false, dryRun: false)
                    wizard?.link = nil
                    wizard?.preview = nil
                }
                link = try await backend.calendarCreateLink(
                    TodoCalendarLinkRequest(
                        accountId: account.id, calendarUrl: url, list: current.listId, tag: tag,
                        options: current.options))
            }
            wizard?.link = link
            show(try await backend.calendarPreview(linkId: link.id, existing: current.existing, pairs: nil))
            wizard?.stale = nil
            wizard?.step = .preview
        } catch {
            wizard?.problem = TodoCalendarProblem.of(error).message
        }
        wizard?.busy = false
    }

    /// Back from the preview to step 3, with the link's own list, tag and options in it.
    public func backFromPreview() {
        guard let link = wizard?.link else { return }
        wizard?.listId = link.listId
        wizard?.tag = link.tag ?? ""
        wizard?.options = link.options
        wizard?.problem = nil
        wizard?.step = .scope
    }

    public func backToCalendars() {
        wizard?.step = .calendar
        wizard?.problem = nil
    }

    public func backToAccount() {
        wizard?.step = .account
        wizard?.problem = nil
    }

    /// One step back, the way the bar's Back reads: from step 3 to step 2 also when it was reopened
    /// from the preview (the preview is reached again by "Show the preview"). Step 1 has none, and
    /// nothing moves while a request is in flight.
    public func stepBack() {
        guard let wizard, !wizard.busy else { return }
        if wizard.step == .calendar {
            backToAccount()
        } else if wizard.step == .scope {
            backToCalendars()
        } else if wizard.step == .preview {
            backFromPreview()
        }
    }

    public func setNewName(_ name: String) { wizard?.newName = name }

    /// Choosing what happens to events already in the calendar reads the preview again, so it shows
    /// what that choice does before anything starts.
    public func chooseExisting(_ existing: TodoCalendarExisting) async {
        guard wizard?.existing != existing else { return }
        wizard?.existing = existing
        await refreshPreview()
    }

    public func chooseBesideOther(_ on: Bool) { wizard?.besideOther = on }

    /// The preview again, as the calendar and Todos are now.
    public func refreshPreview() async {
        guard let backend, let link = wizard?.link, wizard?.busy != true, let existing = wizard?.existing else {
            return
        }
        wizard?.busy = true
        do {
            show(try await backend.calendarPreview(linkId: link.id, existing: existing, pairs: nil))
            wizard?.stale = nil
            wizard?.problem = nil
        } catch {
            wizard?.problem = TodoCalendarProblem.of(error).message
        }
        wizard?.busy = false
    }

    private func show(_ preview: TodoCalendarPreview) {
        let offered = max(wizard?.offered ?? 0, preview.importable)
        wizard?.preview = preview
        wizard?.offered = offered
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
            let done = try await backend.calendarStart(
                linkId: link.id,
                TodoCalendarStartRequest(
                    previewId: preview.id, existing: current.existing, besideOther: current.besideOther))
            // The running link is drawn the moment the steps close; the read that follows confirms it.
            replace(done.link)
            wizard = nil
            await reload()
        } catch {
            let problem = TodoCalendarProblem.of(error)
            if problem.code == "preview_stale", let fresh = problem.preview {
                // A refusal that only brings the todos the person's own choice makes is not the calendar moving.
                let imports = { (of: TodoCalendarPreview) in of.effects.filter { $0.kind == "import" }.count }
                let chosen = current.existing == .fromToday && imports(fresh) > imports(preview)
                wizard?.stale = chosen ? .chosen : .moved
                wizard?.staleAnswers += 1
                show(fresh)
                wizard?.besideOther = false
            } else {
                wizard?.problem = problem.message
            }
            wizard?.busy = false
        }
    }

    // MARK: - A connected link

    /// What a new password came to.
    public enum PasswordOutcome: Equatable, Sendable {
        case saved
        /// The server refused it: the field is typed again.
        case refused
        /// Anything else (no connection, a limit): what was typed is kept for another try.
        case failed
    }

    /// Saves a new password. Where step 2 waited for it the list is read again; on a connected link
    /// a sync runs, so a failed-check line does not outlive the password it blamed.
    public func setPassword(accountId: String, password: String) async -> PasswordOutcome {
        guard let backend else { return .failed }
        working.insert(accountId)
        problems[accountId] = nil
        notes[.account(accountId)] = nil
        let outcome: PasswordOutcome
        do {
            _ = try await backend.calendarSetPassword(
                accountId: accountId, TodoCalendarPasswordRequest(password: password))
            outcome = .saved
        } catch {
            let problem = TodoCalendarProblem.of(error)
            problems[accountId] = problem.isRefusedSignIn ? TodoCalendarProblem.passwordRefused : problem.message
            outcome = problem.isRefusedSignIn ? .refused : .failed
        }
        working.remove(accountId)
        guard outcome == .saved else { return outcome }
        await reload()
        if wizard?.needsPassword == true, wizard?.account?.id == accountId {
            wizard?.account = account(accountId) ?? wizard?.account
            await readCalendars()
            return outcome
        }
        let running = answer?.links.filter { $0.accountId == accountId && $0.state == .active } ?? []
        if running.isEmpty {
            notes[.account(accountId)] = "The new password is saved."
        } else {
            for link in running { await syncNow(link) }
        }
        return outcome
    }

    /// Forgets an account no link uses, and its password.
    public func forgetAccount(_ account: TodoCalendarAccount) async {
        guard let backend else { return }
        working.insert(account.id)
        problems[account.id] = nil
        do {
            _ = try await backend.calendarForgetAccount(accountId: account.id)
        } catch {
            problems[account.id] = TodoCalendarProblem.of(error).message
        }
        working.remove(account.id)
        await reload()
    }

    /// Accounts no link uses: each can carry on connecting at step 2, or be forgotten.
    public var unusedAccounts: [TodoCalendarAccount] {
        guard let answer else { return [] }
        return answer.accounts.filter { account in
            account.state == .ok && !answer.links.contains { $0.accountId == account.id }
        }
    }

    /// Every account slot is taken.
    public var accountsFull: Bool {
        guard let answer else { return false }
        return answer.accounts.count >= answer.limits.accounts
    }

    public func setPaused(_ link: TodoCalendarLink, paused: Bool) async {
        guard let backend else { return }
        await act(on: link.id) {
            self.replace(try await backend.calendarPatchLink(id: link.id, TodoCalendarLinkPatch(paused: paused)))
        }
    }

    public func syncNow(_ link: TodoCalendarLink) async {
        guard let backend else { return }
        await act(on: link.id) {
            let done = try await backend.calendarSync(linkId: link.id)
            self.replace(done.link)
            switch done.status {
            case .busy: self.notes[.sync(link.id)] = "A sync is running. Yours is queued and runs right after it."
            case .failed:
                self.notes[.sync(link.id)] = "The sync could not finish. The reason is shown on this connection."
            default: self.notes[.sync(link.id)] = nil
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
                id = try await backend.calendarPreview(linkId: link.id, existing: nil, pairs: nil).id
            }
            do {
                let done = try await backend.calendarResolve(
                    linkId: link.id, TodoCalendarResolveRequest(previewId: id, action: action, pairs: nil))
                self.replace(done.link)
                self.previews[link.id] = nil
            } catch {
                let problem = TodoCalendarProblem.of(error)
                guard problem.code == "preview_stale" else { throw error }
                // The pass drawn is out of date: draw the one the server now has, so the buttons name what they do.
                if let fresh = problem.preview {
                    self.previews[link.id] = fresh
                } else {
                    self.previews[link.id] = try await backend.calendarPreview(
                        linkId: link.id, existing: nil, pairs: nil)
                }
                self.problems[link.id] = TodoCalendarProblem.heldStale
            }
        }
        await reload()
        if action == .apply { await todosChanged?() }
    }

    /// "Make a todo" for one left-alone event. The server's answer says whether the event is still
    /// left alone; its note says which happened.
    public func makeTodo(_ link: TodoCalendarLink, uid: String) async {
        guard let backend else { return }
        let title = link.leftAlone.flatMap(\.items).first { $0.uid == uid }?.title ?? ""
        let name = title.isEmpty ? "that event" : "“\(title)”"
        notes[.madeTodo(link.id)] = nil
        await act(on: link.id, refusedAt: .madeTodoRefused(link.id)) {
            let fresh = try await backend.calendarPreview(linkId: link.id, existing: nil, pairs: [uid])
            let done = try await backend.calendarResolve(
                linkId: link.id, TodoCalendarResolveRequest(previewId: fresh.id, action: .apply, pairs: [uid]))
            self.replace(done.link)
            let still = done.link.leftAlone.contains { $0.items.contains { $0.uid == uid } }
            self.notes[.madeTodo(link.id)] =
                still
                ? "No todo was made from \(name): the event is still left alone." : "A todo was made from \(name)."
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
        notes[.activity(link.id)] = nil
        switch await undoChange(changeId) {
        case .undone: break
        case .nothingToUndo: notes[.activity(link.id)] = "There is nothing left to undo for that line."
        case .refused(let message): notes[.activity(link.id)] = message
        case .failed: notes[.activity(link.id)] = "No connection to the server. Nothing was changed."
        }
        await loadActivity(link)
    }

    /// "Undo since…": asks the server what it would take back and keeps the answer for the
    /// confirmation. Nothing is changed.
    public func planUndo(_ link: TodoCalendarLink, since line: TodoCalendarActivityLine) async {
        guard let backend, let seq = line.seqBefore else { return }
        await act(on: link.id, refusedAt: .activity(link.id)) {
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
        await act(on: link.id, refusedAt: .activity(link.id)) {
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

    /// One action on a link: marks it working, clears its refusal, and keeps the next one's. A
    /// refusal answers at `spot` when the action has one beside its control, else at the link.
    private func act(on id: String, refusedAt spot: NoteSpot? = nil, _ body: () async throws -> Void) async {
        working.insert(id)
        problems[id] = nil
        if let spot { notes[spot] = nil }
        do {
            try await body()
        } catch {
            let message = TodoCalendarProblem.of(error).message
            if let spot { notes[spot] = message } else { problems[id] = message }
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
