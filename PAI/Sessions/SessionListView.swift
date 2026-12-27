import PAIKit
import SwiftUI

/// The sessions' first screen, opened from the start screen: the machine chips, the session list,
/// and the system search field.
///
/// The search field is `.searchable`, not a hand-rolled one — the platform gives scroll-to-reveal
/// and a Cancel button for free, which is exactly what the web has to build by hand because it
/// has no such control to reach for. A plain `List` already gives fixed-height rows the
/// virtualization a long list needs, so nothing beyond that is needed here.
struct SessionListView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.listColumn) private var listColumn: Route?
    @Environment(SessionListStore.self) private var sessions
    @Environment(MachineStore.self) private var machines
    @Environment(ToastCenter.self) private var toasts

    /// The synced list (source A) has no loading state of its own in the store — it starts life
    /// already loaded via `loadInitialSessions()`. This tracks the one gap that leaves: the
    /// moment between the view appearing and that first await returning, when `rows` is
    /// genuinely empty but showing "No sessions yet" would be a false claim. A list the store
    /// read before this screen was opened is shown at once (`hasLoadedSessions`).
    @State private var hasLoadedInitialSessions = false
    @State private var isPresentingCreateSession = false
    @State private var isSearching = false
    @State private var actionsSheetTarget: SessionActionsTarget?

    /// How many rows before the end trigger the next page — a screen or so at this row's fixed
    /// height, never at the last row itself.
    private static let loadMoreLeadRows = 8

    private var newSessionIsRecording: Bool {
        environment.connection?.voice.isRecording(draftKey: DraftKey.newSession) ?? false
    }

    var body: some View {
        VStack(spacing: 0) {
            // A guest sees every session of theirs, scheduled ones included, as on the web.
            if !environment.capabilities.isGuest { scopePicker }
            filterChips
            list
        }
        .paiScreenBackground()
        .onChange(of: environment.capabilities.isGuest, initial: true) { _, isGuest in
            if isGuest, sessions.scope != .both { sessions.setScope(.both) }
        }
        .fixtureFact("sessionListRows", "\(sessions.rows.count)")
        .fixtureFact(
            "sessionListWaiting",
            "\(sessions.waitingCount.map(String.init) ?? "-") only=\(sessions.waitingOnly) rows=\(sessions.waitingRows.count)"
        )
        .fixtureFact(
            "sessionListFilters",
            "\(sessions.scope.rawValue) hideClosed=\(sessions.hideClosed) machine=\(sessions.machineFilter ?? "-")"
        )
        .navigationTitle("Sessions")
        // Asked for, since a pushed screen takes its title's size from the screen under it.
        .navigationBarTitleDisplayMode(.large)
        // The system search field: scroll-to-reveal and a Cancel button for free, rather than
        // the hand-rolled field the web needs (it has no such control to reach for).
        .searchable(text: filterTextBinding, isPresented: $isSearching, prompt: filterPlaceholder)
        // An opened search starts with its own defaults, which the store owns.
        .onChange(of: isSearching) { _, searching in sessions.setSearching(searching) }
        // Semantic search moved here from its own title-bar icon — `.searchScopes` is
        // the native element for exactly this shape (Mail's "Current Mailbox"/"All Mailboxes" is
        // the same primitive), and it appears only while the search field itself is active,
        // which a toolbar icon cannot do. A button living inside `.searchable`'s own field is not
        // an option SwiftUI exposes; a scope bar is the closest native equivalent that still
        // reads as part of the search bar rather than a separate control.
        .searchScopes(semanticScopeBinding) {
            Text("Text").tag(SessionSearchScope.text)
            Text("Meaning").tag(SessionSearchScope.meaning)
        }
        .onSubmit(of: .search) { sessions.commitFilterTextNow() }
        .appHeader(
            before: { newSessionButton },
            after: { settingsButton }
        )
        .task {
            // Guarded, because pushing a session and coming back re-runs this: a second
            // `loadInitialSessions` replaces the list wholesale and resets the paging cursor, so
            // returning from a session would silently discard everything scrolled to so far.
            guard !hasLoadedInitialSessions else { return }
            #if DEBUG
                applyFixtureFilters()
            #endif
            // A list the store already holds is brought up to date, never read from the top
            // again: that would drop the pages scrolled to on an earlier visit.
            if sessions.hasLoadedSessions {
                await sessions.pollSyncedSessions()
            } else {
                await sessions.loadInitialSessions()
            }
            hasLoadedInitialSessions = true
            #if DEBUG
                // A sweep shot of the filter on: a chip cannot be tapped from a launch flag.
                if PaiFixtureLaunch.sessionsWaitingOn() { await sessions.setWaitingOnly(true) }
            #endif
        }
        .task(id: machines.allMachines.map(\.slug)) {
            sessions.restoreMachineFilter(knownSlugs: Set(machines.allMachines.map(\.slug)))
        }
        .sheet(isPresented: $isPresentingCreateSession) {
            CreateSessionView()
        }
        .sheet(item: $actionsSheetTarget) { target in
            SessionActionsSheet(sessionId: target.id)
        }
    }

    /// A take on the new-session screen has no row of its own, so its way back is this button,
    /// which shows it for as long as the microphone is held.
    private var newSessionButton: some View {
        Button {
            isPresentingCreateSession = true
        } label: {
            if newSessionIsRecording {
                Image(systemName: "mic.fill")
                    .foregroundStyle(PaiPalette.Semantic.errorText)
                    .accessibilityLabel("New session, recording")
            } else {
                Image(systemName: "plus")
            }
        }
        .accessibilityIdentifier("new-session")
    }

    private var settingsButton: some View {
        Button {
            environment.router.surface(.settings)
        } label: {
            Image(systemName: Sign.settings.symbol)
        }
        .accessibilityIdentifier("open-settings")
    }

    // MARK: - The list

    /// The ordinary list, mounted whatever the waiting filter says, and — while the filter is
    /// on — the filter's own list laid over it on an opaque ground. The covered list is out of
    /// VoiceOver and of hit testing, so nothing scrolls it and nothing re-lays it out: the place
    /// it was scrolled to is kept because nothing moved, and a second tap on the chip uncovers
    /// exactly that list.
    private var list: some View {
        ZStack(alignment: .top) {
            ordinaryList
                .allowsHitTesting(!sessions.waitingOnly)
                .accessibilityHidden(sessions.waitingOnly)
            if sessions.waitingOnly {
                waitingList
            }
        }
    }

    private var ordinaryList: some View {
        List {
            if let error = sessions.searchError {
                searchErrorRow(error)
                    .listRowSeparator(.hidden)
            }
            semanticStatusRow
            if let notice = sessions.truncationNotice {
                Text(notice)
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.Semantic.textMuted)
                    .listRowSeparator(.hidden)
                    .listRowBackground(PaiPalette.Semantic.screenBackground)
                    .accessibilityIdentifier("search-truncated")
            }
            content
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        // The floating search pill is translucent: room under the last row lets it scroll clear.
        .contentMargins(.bottom, 64, for: .scrollContent)
        .refreshable {
            // Server-filtered results (a machine chip or a query) go stale by design while
            // active — nothing pushes into them, and this pull only ever refreshes the synced
            // list, matching how the web restores the live picture: by clearing filters, not by
            // this gesture.
            await sessions.pollSyncedSessions()
        }
        .accessibilityIdentifier("session-list")
        // Row content updates live, positions do not: the store holds the order while the list is
        // touched, scrolling, or scrolled away from its top, and renews it in one step once it
        // is quiet. These report the three conditions, and the step is animated as one move.
        .onScrollGeometryChange(for: Double.self, of: { Double($0.contentOffset.y + $0.contentInsets.top) }) {
            _, offset in
            sessions.setListAwayFromTop(offset > SessionOrderSettler.awayFromTopPoints)
            sessions.noteListInteraction()
        }
        .onScrollPhaseChange { _, phase in
            sessions.setListTouching(phase == .tracking || phase == .interacting)
        }
        .animation(.easeOut(duration: 0.22), value: sessions.orderRevision)
        .onDisappear { sessions.releaseListHold() }
    }

    /// The waiting filter's own list: the server's waiting page under the store's `waitingRows`,
    /// with its own empty state and paging. Its ground is opaque, so the covered list shows
    /// neither through it nor to a finger or VoiceOver. It reports a finger on its rows
    /// (`setListTouching`) and nothing else: where the list stands and its scrolling say
    /// something about the ORDINARY list, which this list covers.
    private var waitingList: some View {
        List {
            waitingContent
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(PaiPalette.Semantic.screenBackground)
        .contentMargins(.bottom, 64, for: .scrollContent)
        .accessibilityIdentifier("session-list-waiting")
        .onScrollPhaseChange { _, phase in
            sessions.setListTouching(phase == .tracking || phase == .interacting)
        }
        .animation(.easeOut(duration: 0.22), value: sessions.orderRevision)
        // The filter can end by itself with a finger still down, and no phase change follows then.
        .onDisappear { sessions.setListTouching(false) }
    }

    @ViewBuilder
    private var content: some View {
        if !hasLoadedInitialSessions && !sessions.hasLoadedSessions && !sessions.isServerFiltered {
            centeredRow { ProgressView() }
        } else {
            switch sessions.emptyState {
            case .none:
                EmptyView()
            case .loadingFirstResults:
                centeredRow { ProgressView() }
            case .noSessionsYet:
                centeredRow { emptyStateText("No sessions yet") }
            case .noMatchingSessions:
                centeredRow { emptyStateText("No matching sessions") }
            case .noWaitingSessions:
                centeredRow { emptyStateText("No sessions waiting on you") }
            case .searchingByMeaning:
                // The status line above already says so.
                EmptyView()
            }

            ForEach(Array(sessions.rows.enumerated()), id: \.element.id) { index, row in
                if row.startsLessLikely {
                    LessLikelyDividerRow()
                }
                sessionRow(row)
                    .onAppear {
                        guard sessions.hasMoreRows, !sessions.isLoadingMoreRows,
                            index >= sessions.rows.count - Self.loadMoreLeadRows
                        else { return }
                        Task { await sessions.loadMoreRows() }
                    }
            }

            if sessions.isLoadingMoreRows {
                centeredRow { ProgressView() }
            }
        }
    }

    /// The waiting filter's rows, empty state and paging, each read under its own name.
    @ViewBuilder
    private var waitingContent: some View {
        switch sessions.waitingEmptyState {
        case .none:
            EmptyView()
        case .loadingFirstResults:
            centeredRow { ProgressView() }
        case .noWaitingSessions:
            centeredRow { emptyStateText("No sessions waiting on you") }
        default:
            EmptyView()
        }
        ForEach(Array(sessions.waitingRows.enumerated()), id: \.element.id) { index, row in
            sessionRow(row)
                .onAppear {
                    guard sessions.waitingHasMoreRows, !sessions.waitingIsLoadingMoreRows,
                        index >= sessions.waitingRows.count - Self.loadMoreLeadRows
                    else { return }
                    Task { await sessions.loadMoreWaitingRows() }
                }
        }
        if sessions.waitingIsLoadingMoreRows {
            centeredRow { ProgressView() }
        }
    }

    /// One conversation's row, with its swipe actions and its long-press menu: the ordinary list
    /// and the waiting filter's list draw the same row. The row stands on the screen's ground
    /// rather than the black a plain list's rows paint themselves in the dark; `marksOpenBeside`
    /// comes after it so the open row's accent still wins on an iPad.
    private func sessionRow(_ row: SessionListRow) -> some View {
        SessionRowButton(row: row) {
            environment.router.show(.session(id: row.id), from: listColumn)
        }
        .listRowBackground(PaiPalette.Semantic.screenBackground)
        .marksOpenBeside(environment.router.openSessionID == row.id)
        // The text matches wait, muted, for the tiered result to replace them.
        .opacity(sessions.semanticStatus == .searching ? 0.5 : 1)
        // The only two swipe actions left: pin/unpin on the trailing edge (a thumb's
        // right-to-left swipe), close on the leading edge below. The full options menu —
        // Subagents, Spec and everything else — moved to long-press only, so a swipe can never
        // open it by accident.
        .swipeActions(edge: .trailing) {
            Button {
                sessions.togglePinned(id: row.id)
            } label: {
                Label(
                    row.session.pinnedAt == nil ? "Pin" : "Unpin",
                    systemImage: row.session.pinnedAt == nil ? Sign.pin.symbol : "pin.slash")
            }
            .tint(PaiPalette.primary500)
        }
        // Closing from the other edge, on the same terms the trailing set keeps: the swipe
        // reveals a button rather than firing on its own (`allowsFullSwipe: false`), because a
        // full swipe is what a thumb produces by accident while scrolling, and closing a session
        // kills its process. A session already closed offers nothing.
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            if row.session.state != .closed {
                Button {
                    sessions.closeSession(id: row.id) { message in
                        toasts.show(message, kind: .error)
                    }
                } label: {
                    Label("Close", systemImage: Sign.closeSession.symbol)
                }
                .tint(PaiPalette.Semantic.errorText)
            }
        }
        // `.highPriorityGesture`, not `.onLongPressGesture`: the row is a `Button`, and a bare
        // gesture modifier competes with the button's own tap recognition rather than taking
        // precedence over it — which resolves inconsistently, and the way it goes wrong is a long
        // press that opens the sheet *and* navigates into the session on release. A long press
        // that never reaches its duration still fails cleanly and leaves the tap to the button.
        .highPriorityGesture(
            LongPressGesture(minimumDuration: 0.45)
                .onEnded { _ in actionsSheetTarget = SessionActionsTarget(id: row.id) }
        )
    }

    @ViewBuilder
    private func centeredRow<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        HStack {
            Spacer()
            content()
            Spacer()
        }
        .padding(.vertical, 24)
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    private func emptyStateText(_ text: String) -> some View {
        Text(text)
            .font(PaiTypography.body.font)
            .foregroundStyle(PaiPalette.Semantic.textMuted)
    }

    // MARK: - Filter accessories
    //
    // The search FIELD itself is `.searchable` on the body above; a search-specific error is the
    // one thing that does not fit that control. It lives as an ordinary first row in the list
    // rather than pinned chrome, since it applies only to a failed search.

    /// One static line about the semantic query: that it is running (the text matches below are
    /// provisional) or that the server could not answer. Nothing here animates.
    @ViewBuilder
    private var semanticStatusRow: some View {
        switch sessions.semanticStatus {
        case .searching:
            semanticStatusText(SemanticSearchPhase.searchingLabel)
        case .unavailable:
            semanticStatusText(SemanticSearchPhase.unavailableLabel)
        case .idle, .ready, .failed:
            EmptyView()
        }
    }

    private func semanticStatusText(_ text: String) -> some View {
        Text(text)
            .font(PaiTypography.caption.font)
            .foregroundStyle(PaiPalette.Semantic.textMuted)
            .listRowSeparator(.hidden)
            .listRowBackground(PaiPalette.Semantic.screenBackground)
            .accessibilityIdentifier("semantic-status")
    }

    private func searchErrorRow(_ error: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: Sign.attention.symbol)
            Text(error).lineLimit(1)
        }
        .font(PaiTypography.caption.font)
        .foregroundStyle(PaiPalette.Semantic.errorText)
        .listRowBackground(PaiPalette.Semantic.screenBackground)
    }

    private var filterTextBinding: Binding<String> {
        Binding(get: { sessions.filterQueryText }, set: { sessions.updateFilterText($0) })
    }

    private var semanticScopeBinding: Binding<SessionSearchScope> {
        Binding(
            get: { sessions.semanticMode ? .meaning : .text },
            set: { sessions.setSemanticMode($0 == .meaning) }
        )
    }

    private var timeWindowBinding: Binding<TimeWindow?> {
        Binding(get: { sessions.timeWindow }, set: { sessions.setTimeWindow($0) })
    }

    private var filterPlaceholder: String {
        sessions.semanticMode ? "Search by meaning…" : "Filter sessions or paste an id…"
    }

    #if DEBUG
        /// `-PaiFixtureSessionFilters hideClosed|machine|both`: starts with the filters set, since
        /// a menu opens only on a tap and a screenshot shows the chips it leaves behind.
        private func applyFixtureFilters() {
            guard let named = PaiFixtureLaunch.requestedSessionFilters() else { return }
            if named == "hideClosed" || named == "both" { sessions.setHideClosed(true) }
            if named == "machine" || named == "both" { sessions.setMachineFilter("laptop") }
        }
    #endif

    // MARK: - Filter chips

    /// Manual / Scheduled / Both: which sessions the list is about, independent of the filters
    /// below it, which narrow further within the chosen view.
    private var scopePicker: some View {
        Picker("Sessions", selection: scopeBinding) {
            ForEach(SessionListScope.allCases, id: \.self) { scope in
                Text(scope.title).tag(scope)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
        .accessibilityIdentifier("session-filter-scope")
    }

    private var scopeBinding: Binding<SessionListScope> {
        Binding(get: { sessions.scope }, set: { sessions.setScope($0) })
    }

    /// The machine choice only earns its place once there is a choice to make: one machine means
    /// no machine section in the filters menu.
    private var showsMachineChoice: Bool {
        MachineStore.hasMultipleAgents(machines.allMachines)
    }

    /// The chosen machine's display name; the slug itself while the machine list has not named it.
    private var machineFilterName: String? {
        guard let slug = sessions.machineFilter else { return nil }
        return machines.allMachines.first { $0.slug == slug }?.displayName ?? slug
    }

    private var filtersAreSet: Bool {
        sessions.hideClosed || sessions.machineFilter != nil || sessions.showHidden
    }

    private var showHiddenBinding: Binding<Bool> {
        Binding(get: { sessions.showHidden }, set: { sessions.setShowHidden($0) })
    }

    private var hideClosedBinding: Binding<Bool> {
        Binding(get: { sessions.hideClosed }, set: { sessions.setHideClosed($0) })
    }

    private var machineBinding: Binding<String?> {
        Binding(get: { sessions.machineFilter }, set: { sessions.setMachineFilter($0) })
    }

    private var filterChips: some View {
        HStack(spacing: 0) {
            waitingChip
            chipScroller
            FiltersMenuButton(
                hideClosed: hideClosedBinding,
                showHidden: showHiddenBinding,
                machine: machineBinding,
                machines: showsMachineChoice ? machines.allMachines : [],
                isSet: filtersAreSet
            )
            TimeWindowButton(window: timeWindowBinding)
                .padding(.trailing, 8)
        }
        .padding(.bottom, 6)
    }

    /// "N waiting on you", only while the server counts conversations waiting on the reader —
    /// no header, no chip. A tap shows only those, a second tap uncovers the list as it was.
    /// It sits in this row, whose height the fixed-height controls beside it set; its text size
    /// is capped at the default category, so the chip changes only the row's horizontal layout
    /// and never its height — at any text size.
    @ViewBuilder
    private var waitingChip: some View {
        if let count = sessions.waitingCount, count > 0 {
            Button {
                toggleWaiting()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: Sign.waiting.symbol)
                    Text("\(count) waiting on you")
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    if sessions.waitingOnly {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                    }
                }
                .font(PaiTypography.captionEmphasized.font)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(PaiPalette.Semantic.warningBackground, in: Capsule())
                .foregroundStyle(PaiPalette.Semantic.warningText)
            }
            .buttonStyle(.plain)
            .dynamicTypeSize(...DynamicTypeSize.large)
            .padding(.leading, 12)
            .accessibilityLabel("\(count) waiting on you")
            .accessibilityHint(
                sessions.waitingOnly
                    ? "Shows every session again" : "Shows only the sessions waiting on you"
            )
            .accessibilityAddTraits(sessions.waitingOnly ? .isSelected : [])
            .accessibilityIdentifier("waiting-chip")
        }
    }

    /// The chip's tap: the filter's own list covers the ordinary one or uncovers it. The ordinary
    /// list underneath never moved, so there is no position to restore.
    private func toggleWaiting() {
        Task { await sessions.setWaitingOnly(!sessions.waitingOnly) }
    }

    /// Only what is set, each clearable with a tap: the machine, "Closed hidden" and the time
    /// window. Nothing shows while no filter is on.
    private var chipScroller: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if let name = machineFilterName {
                    ClearableChip(title: name, label: "Clear machine \(name)", id: "machine-filter-chip") {
                        sessions.setMachineFilter(nil)
                    }
                }
                if sessions.hideClosed {
                    ClearableChip(title: "Closed hidden", label: "Clear Closed hidden", id: "hide-closed-chip") {
                        sessions.setHideClosed(false)
                    }
                }
                if sessions.showHidden {
                    ClearableChip(title: "Hidden shown", label: "Clear Hidden shown", id: "show-hidden-chip") {
                        sessions.setShowHidden(false)
                    }
                }
                TimeWindowChip(window: timeWindowBinding)
            }
            .padding(.horizontal, 12)
        }
        .frame(maxWidth: .infinity, minHeight: 32)
    }
}

/// The sliders button beside the clock: "Hide closed sessions", "Show hidden" and, with more than one
/// machine, the machine choice. Drawn in the accent colour while either is set, like the clock.
private struct FiltersMenuButton: View {
    @Binding var hideClosed: Bool
    @Binding var showHidden: Bool
    @Binding var machine: String?
    let machines: [Machine]
    let isSet: Bool

    var body: some View {
        Menu {
            Toggle("Hide closed sessions", isOn: $hideClosed)
            Toggle(isOn: $showHidden) {
                Label("Show hidden", systemImage: Sign.hideSession.symbol)
            }
            if !machines.isEmpty {
                Picker("Machine", selection: $machine) {
                    Text("All machines").tag(String?.none)
                    ForEach(machines) { machine in
                        Text(machine.displayName).tag(String?.some(machine.slug))
                    }
                }
                .pickerStyle(.inline)
            }
        } label: {
            Image(systemName: Sign.filter.symbol)
                .font(.system(size: 17))
                .foregroundStyle(isSet ? PaiPalette.primary500 : PaiPalette.Semantic.textMuted)
                .frame(width: 36, height: 32)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(isSet ? "More filters, active" : "More filters")
        .accessibilityIdentifier("session-filters-button")
    }
}

/// A set filter as a small accent pill with an X; tapping clears it. Same look as
/// ``TimeWindowChip``.
private struct ClearableChip: View {
    let title: String
    let label: String
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
            }
            .font(PaiTypography.captionEmphasized.font)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(PaiPalette.Semantic.accentBackground, in: Capsule())
            .foregroundStyle(PaiPalette.Semantic.accentText)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }
}

/// A tappable row wrapper — `SessionRow` itself stays a plain display view.
private struct SessionRowButton: View {
    let row: SessionListRow
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            SessionRow(row: row)
                // Without this the row answers only where it draws — its title, its timestamp,
                // its badges — and the empty width its `Spacer()` opens up is dead. The same
                // shape is what the long-press gesture below hit-tests against, so a press in
                // that gap opened nothing either.
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityIdentifier("session-row-\(row.id)")
    }
}

/// The `.sheet(item:)` target for the session actions sheet — a plain id wrapped just enough to
/// be `Identifiable`, since `String` alone cannot be used as a sheet item.
private struct SessionActionsTarget: Identifiable {
    let id: String
}

/// The two values `.searchScopes` picks between — a plain local `Hashable` type rather than
/// reusing `SessionListStore.semanticMode`'s `Bool` directly, since `.searchScopes` needs
/// distinct, `Text`-labelled cases to render as a scope bar rather than a single toggle.
private enum SessionSearchScope: Hashable {
    case text, meaning
}

/// One row: state dot (or the working ring in its place), warnings, title with a pin when pinned, when it last did
/// anything, token count, and what it has running — matching what the web's row shows, denser
/// than the row this replaces. 🚨 The ring is sized to the dot it replaces so a working row is
/// never taller than an idle one — see `SessionStateIndicator`'s doc comment.
struct SessionRow: View {
    @Environment(SessionListStore.self) private var sessions
    @Environment(MachineStore.self) private var machines
    @Environment(AppEnvironment.self) private var environment
    let row: SessionListRow

    /// A dictation take is running into this session's composer.
    private var isDictatedInto: Bool {
        environment.connection?.voice.isRecording(draftKey: row.id) ?? false
    }

    private var movedPill: String? {
        let target = row.session.transferredToSessionId.flatMap { sessions.session(withId: $0) }
        return SessionMoved.pillText(for: row.session, target: target, machines: machines.allMachines)
    }

    /// The second line: the kind's mark ahead of the rest. At text sizes where the line cannot
    /// hold both, the rest goes beneath the mark rather than being squeezed out.
    @ViewBuilder
    private var metaRow: some View {
        if let sign = row.session.kindMark {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    KindPill(sign: sign)
                    metaItems
                }
                VStack(alignment: .leading, spacing: 2) {
                    KindPill(sign: sign)
                    HStack(spacing: 6) { metaItems }
                }
            }
        } else {
            HStack(spacing: 6) { metaItems }
        }
    }

    @ViewBuilder
    private var metaItems: some View {
        if row.session.isNoMemory { NoMemoryPill() }
        if let movedPill {
            Text(movedPill)
                .font(PaiTypography.captionEmphasized.font)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(PaiPalette.Semantic.raisedSurface, in: Capsule())
                .lineLimit(1)
                .accessibilityIdentifier("session-moved-pill")
        }
        if let activity = SessionTimeFormat.text(for: row.lastActivityAt) {
            Text(activity)
                .lineLimit(1)
        }
        if let counts = row.activityCounts, counts.agents > 0 || counts.tasks > 0 {
            ActivityBadges(counts: counts)
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            SessionStateIndicator(dotState: row.dotState, isWorking: row.isWorking)

            VStack(alignment: .leading, spacing: 2) {
                // The pin follows the title like the web's row, and it keeps its width: a long
                // title truncates, the mark never does.
                HStack(spacing: 6) {
                    Text(row.displayTitle)
                        .font(PaiTypography.body.font)
                        .foregroundStyle(row.isHidden ? PaiPalette.Semantic.textMuted : PaiPalette.Semantic.textPrimary)
                        .lineLimit(2)
                    // A hidden row is in the list because Show hidden is on or a search found it.
                    if row.isHidden {
                        Image(systemName: Sign.hideSession.symbol)
                            .font(PaiTypography.caption.font)
                            .foregroundStyle(PaiPalette.Semantic.textFaint)
                            .layoutPriority(1)
                            .accessibilityLabel("Hidden from the list")
                    }
                    if isDictatedInto {
                        Image(systemName: "mic.fill")
                            .font(PaiTypography.caption.font)
                            .foregroundStyle(PaiPalette.Semantic.errorText)
                            .layoutPriority(1)
                            .accessibilityLabel("Recording into this session")
                            .accessibilityIdentifier("session-row-recording")
                    }
                    if row.showsPin {
                        Image(systemName: Sign.pin.filled)
                            .font(PaiTypography.caption.font)
                            .foregroundStyle(PaiPalette.Semantic.textFaint)
                            .layoutPriority(1)
                            .accessibilityLabel("Pinned")
                    }
                }

                metaRow
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.Semantic.textMuted)
            }

            Spacer()

            if row.showsBlockedWarning {
                Image(systemName: Sign.waiting.symbol)
                    .foregroundStyle(Sign.waiting.color)
                    .accessibilityLabel("Waiting on you")
            }
            if row.showsAttentionWarning {
                Image(systemName: Sign.attention.symbol)
                    .foregroundStyle(Sign.attention.color)
                    .accessibilityLabel("Needs attention")
            }
            if row.showsTokenCount {
                Text(SessionListFormat.formatTokens(row.sessionTokens))
                    .font(PaiTypography.monoLabel.font)
                    .foregroundStyle(PaiPalette.Semantic.textFaint)
            }
        }
        .padding(.vertical, 2)
    }
}

/// What a session has running right now — subagents and background shells/monitors. Each half
/// disappears on its own at zero, matching `ActivityBadges.tsx`, so a number on screen always
/// means something is actually there. `counts.agents` is every subagent still alive, idle ones
/// included — `person.2.fill` pairs with the web's lucide `Users` for the same reason: there is
/// no SF Symbol matching a "robot" glyph, so both sides draw this as people working for the user
/// rather than as hardware. Shown in the list beside a row's timestamp and in the session header
/// beside its token figure, exactly as the web shows it in both places.
struct ActivityBadges: View {
    let counts: ActivityCounts

    var body: some View {
        HStack(spacing: 6) {
            if counts.agents > 0 {
                Label("\(counts.agents)", systemImage: Sign.subagents.filled)
                    .accessibilityLabel("\(counts.agents) subagent(s) running")
            }
            if counts.tasks > 0 {
                Label("\(counts.tasks)", systemImage: Sign.terminal.symbol)
                    .accessibilityLabel("\(counts.tasks) background task(s) running")
            }
        }
        .labelStyle(.titleAndIcon)
        .font(PaiTypography.caption.font)
    }
}

/// The row's timestamp string — pure presentation over `SessionListFormat.timeBucket`, which is
/// the tested half; picking a `DateFormatter`/`Date.FormatStyle` template per bucket is left to
/// the view on purpose (see that type's doc comment).
enum SessionTimeFormat {

    static func text(for isoString: String?) -> String? {
        guard let isoString, let date = parse(isoString) else { return nil }
        switch SessionListFormat.timeBucket(for: date) {
        case .today:
            return date.formatted(date: .omitted, time: .shortened)
        case .thisWeek:
            return date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
        case .older:
            return date.formatted(.dateTime.month(.abbreviated).day())
        }
    }

    private static func parse(_ text: String) -> Date? {
        IsoTimestamp.date(from: text)
    }
}
