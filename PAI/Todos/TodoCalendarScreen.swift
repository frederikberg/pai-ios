import PAIKit
import SwiftUI

/// The mark on a settings entry when a calendar link or sync needs the person (`/me`'s
/// `calendar_attention`). It does not move.
struct TodoCalendarAttentionDot: View {
    var body: some View {
        Circle()
            .fill(PaiPalette.Semantic.errorText)
            .frame(width: 9, height: 9)
            .accessibilityLabel("Needs your attention")
    }
}

/// Todos' Calendar settings: connect a CalDAV calendar so todos with a day appear there as events,
/// and read what the sync is doing. The same states as the web. Everything it decides is in
/// `TodoCalendarStore`; this draws it.
struct TodoCalendarScreen: View {
    @Environment(AppEnvironment.self) private var environment
    // The store's initializer only sets state, so a copy made again with this view is harmless.
    @State private var store = TodoCalendarStore()

    var body: some View {
        content
            .navigationTitle("Calendar")
            .navigationBarTitleDisplayMode(.inline)
            .task { await prepare() }
            .fixtureFact("todosCalendar", fixtureState)
    }

    @ViewBuilder private var content: some View {
        if store.wizard != nil {
            TodoCalendarConnect(store: store, lists: writableLists, tags: environment.todos.me?.tags ?? [])
        } else {
            TodoCalendarOverview(store: store, lists: writableLists, signedIn: environment.connection != nil)
        }
    }

    /// Lists a link can sync: the person's own, or ones they may change.
    private var writableLists: [TodoList] {
        environment.todos.lists.filter { !$0.archived && ($0.role == .owner || $0.role == .editor) }
    }

    private var fixtureState: String {
        guard let wizard = store.wizard else { return store.load == .ready ? "overview" : "loading" }
        return "connect-\(wizard.step)"
    }

    private func prepare() async {
        guard let client = environment.connection?.apiClient else { return }
        let todos = environment.todos
        store.connect(client)
        store.undoChange = { await todos.undo(changeId: $0) }
        store.todosChanged = { await todos.catchUp() }
        store.attentionMayHaveChanged = { _ = await todos.refreshMe() }
        await store.reload()
        #if DEBUG
            await walkFixtureSteps()
        #endif
        await store.follow()
    }

    #if DEBUG
        /// `-PaiFixtureTodosCalendar connect-N` walks the connect steps to step N against the
        /// fixture's answers, so a screenshot can show each one.
        private func walkFixtureSteps() async {
            guard let state = PaiFixtureLaunch.requestedTodosCalendar(), state.hasPrefix("connect-"),
                let step = Int(state.dropFirst("connect-".count).prefix(1)), store.wizard == nil
            else { return }
            store.beginConnect(defaultList: environment.todos.me?.prefs?.defaultListId ?? writableLists.first?.id ?? "")
            if state.hasSuffix("-refused") {
                await store.signIn(address: "cloud.example.org", username: "sam", password: "fixture")
                return
            }
            guard step > 1 else { return }
            await store.signIn(address: "cloud.example.org", username: "sam", password: "fixture")
            guard step > 2 else { return }
            await store.continueFromCalendar()
            guard step > 3 else { return }
            await store.continueFromScope(knownTags: [])
            if state.hasSuffix("-stale") { await store.start() }
        }
    #endif
}

/// What the person sees when no connect step is open: nothing yet, or each link and account.
struct TodoCalendarOverview: View {
    let store: TodoCalendarStore
    let lists: [TodoList]
    let signedIn: Bool

    @Environment(\.scenePhase) private var scenePhase
    @State private var disconnecting: String?
    @State private var applying: String?

    var body: some View {
        Form {
            loaded
        }
        .fixtureScrollsToAnchor()
        .refreshable { await store.reload() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await store.reload() } }
        }
        .confirmationDialog(
            disconnectTitle, isPresented: askingDisconnect, titleVisibility: .visible
        ) {
            disconnectChoices
        } message: {
            Text("Your todos are not touched either way.")
        }
        .confirmationDialog(
            applyQuestion.title, isPresented: askingApply, titleVisibility: .visible
        ) {
            applyButtons
        } message: {
            Text(applyQuestion.message)
        }
        .confirmationDialog(
            removalTitle, isPresented: planningRemoval, titleVisibility: .visible, presenting: store.disconnectPlan
        ) { plan in
            removalButtons(plan)
        } message: { plan in
            Text(removalMessage(plan))
        }
        .confirmationDialog(
            "Undo these changes?", isPresented: planningUndo, titleVisibility: .visible, presenting: store.undoPlan
        ) { plan in
            undoButtons(plan)
        } message: { plan in
            Text(undoMessage(plan))
        }
    }

    // MARK: States

    @ViewBuilder private var loaded: some View {
        if !signedIn {
            Section { Text("Sign in to the PAI server to connect a calendar.") }
        } else {
            switch store.load {
            case .idle, .loading:
                Section { Text("Reading your calendar connections…").foregroundStyle(PaiPalette.Semantic.textMuted) }
            case .failed(let message):
                failedSection(message)
            case .ready:
                readySections
            }
        }
    }

    private func failedSection(_ message: String) -> some View {
        Section {
            Text(message).foregroundStyle(PaiPalette.Semantic.errorText)
            Button("Try again") { Task { await store.reload() } }
        }
    }

    @ViewBuilder private var readySections: some View {
        if let answer = store.answer {
            if answer.links.isEmpty { emptySection }
            ForEach(answer.accounts.filter { $0.state != .ok }) { account in
                TodoCalendarAccountProblem(store: store, account: account)
            }
            ForEach(answer.links) { link in
                TodoCalendarLinkSections(
                    store: store, link: link, account: store.account(link.accountId),
                    listName: lists.first { $0.id == link.listId }?.name ?? "a list",
                    onDisconnect: { disconnecting = link.id }, onApply: { applying = link.id })
            }
            if !store.unusedAccounts.isEmpty { unusedAccountsSection }
            if !answer.links.isEmpty { connectAnotherSection(answer) }
            Section {
                EmptyView()
            } footer: {
                Text(TodoCalendarWords.phoneSyncHelp)
            }
        }
    }

    private var emptySection: some View {
        Section {
            Text("Connect a calendar")
                .font(.headline)
            Text(
                "Todos with a day show up as events in a calendar you already look at. Move or rename an event there and the todo follows; a new event becomes a todo."
            )
            .font(.footnote)
            .foregroundStyle(PaiPalette.Semantic.textMuted)
            Button("Connect a calendar") { begin() }
                .accessibilityIdentifier("todo-calendar-connect")
        }
    }

    private var unusedAccountsSection: some View {
        Section {
            ForEach(store.unusedAccounts) { account in
                TodoCalendarUnusedAccountRow(store: store, account: account, onChoose: { begin(account: account) })
            }
        } header: {
            Text("Accounts without a calendar")
        } footer: {
            Text("Removing an account forgets its password.")
        }
    }

    @ViewBuilder private func connectAnotherSection(_ answer: TodoCalendarAnswer) -> some View {
        if answer.links.count < answer.limits.links {
            Section {
                Button("Connect another calendar") { begin() }
            }
        }
    }

    private var defaultList: String { lists.first { $0.kind == .personal }?.id ?? lists.first?.id ?? "" }

    private func begin() {
        if let account = store.answer?.accounts.first(where: { $0.state == .ok }) {
            begin(account: account)
        } else {
            store.beginConnect(defaultList: defaultList)
        }
    }

    private func begin(account: TodoCalendarAccount) {
        Task { await store.beginConnect(account: account, defaultList: defaultList) }
    }

    // MARK: Apply, disconnect and undo, asked on this one stable view

    private var askingApply: Binding<Bool> {
        Binding(get: { applying != nil }, set: { if !$0 { applying = nil } })
    }

    private var applyQuestion: TodoCalendarWords.ApplyQuestion {
        TodoCalendarWords.applyQuestion(applying.flatMap { store.link($0) }.flatMap { store.heldPreview(of: $0) })
    }

    @ViewBuilder private var applyButtons: some View {
        if let id = applying, let link = store.link(id) {
            Button(
                TodoCalendarWords.applyLabel(store.heldPreview(of: link)),
                role: applyQuestion.deletes ? .destructive : nil
            ) {
                Task { await store.resolve(link, action: .apply) }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var askingDisconnect: Binding<Bool> {
        Binding(get: { disconnecting != nil }, set: { if !$0 { disconnecting = nil } })
    }

    @ViewBuilder private var disconnectChoices: some View {
        if let id = disconnecting, let link = store.link(id) {
            Button("Leave the events") {
                Task { await store.planDisconnect(link, removeEvents: false) }
            }
            Button("Remove the events this connection made", role: .destructive) {
                Task { await store.planDisconnect(link, removeEvents: true) }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var disconnectTitle: String {
        guard let id = disconnecting, let link = store.link(id) else {
            return TodoCalendarWords.disconnectTitle(calendarName: nil)
        }
        return TodoCalendarWords.disconnectTitle(calendarName: link.calendarName)
    }

    private var removalTitle: String {
        guard let plan = store.disconnectPlan, !plan.removeEvents else { return "Remove events?" }
        return TodoCalendarWords.disconnectTitle(calendarName: store.link(plan.linkId)?.calendarName)
    }

    private var planningRemoval: Binding<Bool> {
        Binding(get: { store.disconnectPlan != nil }, set: { if !$0 { store.cancelDisconnect() } })
    }

    @ViewBuilder private func removalButtons(_ plan: TodoCalendarStore.DisconnectPlan) -> some View {
        Button(plan.removeEvents ? "Remove \(plan.events) events" : "Disconnect", role: .destructive) {
            Task { await store.confirmDisconnect(plan) }
        }
        Button("Cancel", role: .cancel) {}
    }

    private func removalMessage(_ plan: TodoCalendarStore.DisconnectPlan) -> String {
        if plan.removeEvents {
            return
                "\(plan.events) events this connection made are deleted from the calendar, in the background. Events people made there stay."
        }
        return "The connection ends. Its \(plan.events) events stay in the calendar."
    }

    private var planningUndo: Binding<Bool> {
        Binding(get: { store.undoPlan != nil }, set: { if !$0 { store.cancelUndo() } })
    }

    @ViewBuilder private func undoButtons(_ plan: TodoCalendarStore.UndoPlan) -> some View {
        Button("Undo \(plan.changes) changes", role: .destructive) {
            Task { await store.confirmUndo(plan) }
        }
        Button("Cancel", role: .cancel) {}
    }

    private func undoMessage(_ plan: TodoCalendarStore.UndoPlan) -> String {
        TodoCalendarWords.undoMessage(changes: plan.changes, todos: plan.todos, removesTodos: plan.removesTodos)
    }
}
