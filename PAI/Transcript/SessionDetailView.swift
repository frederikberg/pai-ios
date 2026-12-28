import Foundation
import PAIKit
import SwiftUI
import UIKit

/// A session's transcript, and the composer under it.
///
/// The list is a `UICollectionView` wrapped for SwiftUI (``TranscriptCollectionView``) — not a
/// plain SwiftUI `List` — with row heights precomputed and cached, never self-sized — what keeps the
/// reader from being moved.
struct SessionDetailView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(SessionListStore.self) private var sessions
    @Environment(MachineStore.self) private var machines
    @Environment(UsageStore.self) private var usageStore
    @Environment(TranscriptStore.self) private var transcript
    @Environment(SettingsStore.self) private var settings
    @Environment(OutboxStore.self) private var outbox
    @Environment(DraftStore.self) private var drafts
    @Environment(ToastCenter.self) private var toasts
    @Environment(VibeAccountStore.self) private var vibeAccount
    @Environment(\.isListBeside) private var isListBeside: Bool
    @Environment(\.pageWidth) private var pageWidth: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize: DynamicTypeSize
    @State private var searchState = TranscriptSearchState()
    /// The steps of folded work, beside the conversation or over it.
    @State private var steps = WorkStepsState()
    @State private var stepsAreTall = false
    @State private var stepsCover = WorkStepsSheet.Covered.nothing
    @State private var itemsPinHeight: CGFloat = 0
    /// The whole screen's width, the steps' room included; `nil` until it was laid out.
    @State private var fullWidth: CGFloat?
    @State private var isPresentingActionsSheet = false
    @State private var forkTarget: MessageForkTarget?
    /// Search this session was picked in the actions sheet: the search opens once the sheet has
    /// left, since a field focused behind a sheet that is still leaving gets no keyboard.
    @State private var searchesAfterActions = false
    @State private var isPresentingArcMenu = false
    @State private var arcSpecTarget: ArcSpecResolution?
    @State private var modelSwitch: SessionModelSwitchStore?
    @State private var isPresentingModelPicker = false
    /// What the server calls each name and the id it means now, for the badge's version.
    @State private var modelCatalog = SessionModelCatalog()
    /// Set only by the fixture screenshot workflow's own `.task` below — see its doc comment.
    /// Never touched by anything a real session does.
    @State private var fixtureImageTarget: FilePreviewTarget?
    /// Read once via `.onGeometryChange` below, not a `GeometryReader` wrapping the screen — a
    /// `GeometryReader` becomes the layout for whatever it contains, and the point here is to
    /// observe the existing `VStack`'s width without changing how it lays out. Starts effectively
    /// infinite rather than `0` so the edge-swipe check below fails closed — no drag can satisfy
    /// `startLocation.x > .greatestFiniteMagnitude - edgeSwipeWidth` — for the one frame before
    /// the real width is known, instead of failing open and accepting a swipe from anywhere.
    @State private var screenWidth: CGFloat = .greatestFiniteMagnitude

    /// How close to the trailing edge a drag must START for the ARC menu swipe to engage — chosen
    /// to match iOS's own edge-swipe hot zone (`UIScreenEdgePanGestureRecognizer`'s is about this
    /// wide) rather than an arbitrary fraction of the screen. Anywhere inside this margin is
    /// outside where a code block or table would ever be scrolled from, since a thumb starting a
    /// horizontal scroll inside one starts over the content, not at the literal screen edge.
    private static let edgeSwipeWidth: CGFloat = 24
    /// Whether this screen has ever seen its session exist. Until it has, a `nil` lookup means
    /// "not fetched yet" — a deep link or a restored route can name a session outside every page
    /// the list has loaded — and leaving on that would close the screen before it opened.
    @State private var hasResolvedSession = false

    let sessionID: String
    /// Where to jump once the transcript is open — set only when this screen was reached from a
    /// notification. `nil` for an ordinary open, which restores the last-read position
    /// exactly as before.
    var initialJumpMessageID: Int? = nil

    var body: some View {
        Group {
            if let connection = environment.connection {
                besideSteps(column(connection), connection)
            } else {
                // Unreachable in practice: `RootView` only shows this screen once the connection
                // exists. A spinner rather than an empty screen, so the impossible case still
                // reads as "not yet" instead of as a broken view.
                ProgressView()
            }
        }
        .paiScreenBackground()
        .navigationTitle(navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("session-detail")
        // The catalogue's Mistral routes follow the sign-in, so it is read again when that flips.
        .task(id: vibeAccount.signInRevision) { await loadModelCatalog() }
        .onChange(of: showsVibeSignIn, initial: true) { _, shown in vibeAccount.sessionBannerShown = shown }
        .onDisappear { vibeAccount.sessionBannerShown = false }
        .toolbar {
            // The Apps button first, then the one way into everything a session can do: search,
            // the terminal and the session's actions are one list in one sheet.
            if !isListBeside {
                ToolbarItem(placement: .topBarTrailing) { AppsButton() }
            }
            ToolbarItem(placement: .topBarTrailing) { FeedbackButton(sessionID: sessionID) }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    isPresentingActionsSheet = true
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("Session actions")
                .accessibilityIdentifier("session-actions-button")
            }
        }
        .sheet(isPresented: $isPresentingActionsSheet, onDismiss: { openSearchAfterActions() }) {
            SessionActionsSheet(
                sessionId: sessionID,
                onSearch: { searchesAfterActions = true },
                conversationOnly: (isOn: transcriptView == .conversation, toggle: { toggleConversationOnly() }),
                onOpenTerminal: { environment.router.push(.terminal(sessionID: sessionID)) })
        }
        .sheet(item: $forkTarget) { target in
            MessageForkSheet(sessionId: sessionID, messageId: target.messageId)
        }
        // A reset gives the session another conversation file: the transcript is read again from
        // its tail, here and on every other device that has it open.
        .onChange(of: currentSession?.claudeSessionId) { old, new in
            guard old != nil, new != old, let api = environment.connection?.apiClient else { return }
            Task {
                guard
                    let entries = try? await api.getMessages(
                        sessionId: sessionID, page: .tail(limit: TranscriptStore.tailLimit))
                else { return }
                transcript.resetToTail(
                    sessionId: sessionID, entries: entries, requestedLimit: TranscriptStore.tailLimit)
            }
        }
        .sheet(isPresented: $isPresentingModelPicker) {
            if let modelSwitch, let session = currentSession {
                if session.kind == .ultrafast {
                    UltraFastSessionModelPickerSheet(store: modelSwitch, session: session)
                } else {
                    SessionModelPickerSheet(
                        store: modelSwitch,
                        current: SessionModelSwitch.currentAlias(session, live: transcript.liveStatus[sessionID]),
                        session: session, live: transcript.liveStatus[sessionID]
                    )
                    .sheetHeights([.medium])
                }
            }
        }
        .filePreview($fixtureImageTarget)
        // The same three the session list's own trailing swipe offers (`SessionListView`) — see
        // that swipe's own doc comment for why "Subagents" is skipped for a subagent itself.
        .confirmationDialog("Session", isPresented: $isPresentingArcMenu, titleVisibility: .hidden) {
            Button("Actions") { isPresentingActionsSheet = true }
            if currentSession?.kind != .subagent {
                Button("Subagents") { environment.router.push(.subagents(parentID: sessionID)) }
            }
            Button("Spec") {
                Task {
                    arcSpecTarget = await resolveArcSpec(
                        claudeSessionID: currentSession?.claudeSessionId,
                        api: environment.connection?.apiClient, router: environment.router)
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .arcSpecPicker($arcSpecTarget, router: environment.router)
        .task {
            // A route restored after relaunch, or a deep link, can name a session outside every
            // page the list has loaded — this is what makes it resolvable regardless.
            await sessions.ensureSessionLoaded(id: sessionID)
        }
        #if DEBUG
            .task {
                // `-PaiFixtureSearchKind <kind>` — the Mac workflow's own way to drive a jump
                // landing with no device interaction. Opens the same way tapping the search icon
                // does, through the state `TranscriptCollectionViewController` already observes,
                // so this exercises exactly the search-virtualization landing path rather than a
                // shortcut invented for the screenshot.
                guard PaiFixtureLaunch.isEnabled(), let rawKind = PaiFixtureLaunch.requestedSearchKind(),
                    let kind = MessageKind(rawValue: rawKind)
                else { return }
                searchState.open()
                searchState.kind = kind
            }
            .task {
                guard PaiFixtureLaunch.isEnabled(), let words = PaiFixtureLaunch.requestedSearchText() else { return }
                searchState.open()
                searchState.query = words
            }
            .task {
                // `-PaiFixtureOpenImage` — how the Mac workflow reaches `FilePreviewViewer`, a
                // `.fullScreenCover` with no `Route` of its own. Presented from here rather than
                // from `SessionAttachmentChipView`'s own tap handling: that chip lives inside a
                // virtualized `UICollectionView` row, built only when scrolled into view, and the
                // fixture corpus's own padding (`PaiFixtures+Transcript.swift`) deliberately puts
                // 848 messages after the one attachment message, well past the default tail
                // window — so the chip for it is never built at all in an ordinary open, and its
                // own `.task` never fires. This screen, unlike a message row, is guaranteed to
                // exist the moment the session route is reached, and fetches the fixture
                // attachment directly by path — independent of whether any particular message is
                // currently loaded or visible.
                guard PaiFixtureLaunch.isEnabled(), PaiFixtureLaunch.opensImageAutomatically(),
                    let apiClient = environment.connection?.apiClient,
                    let result = try? await apiClient.getAttachment(
                        sessionId: sessionID, path: PaiFixtures.attachmentPath),
                    case .ok(let data, _) = result
                else { return }
                fixtureImageTarget = FilePreviewTarget(data: data, filename: "reconcile-diff.png", kind: .image)
            }
            .task {
                guard PaiFixtureLaunch.isEnabled(), PaiFixtureLaunch.opensSessionActions() else { return }
                isPresentingActionsSheet = true
            }
            .task {
                // `-PaiFixtureOpenPdf` — the viewer on a generated PDF; no fetch involved.
                guard PaiFixtureLaunch.isEnabled(), PaiFixtureLaunch.opensPdfAutomatically() else { return }
                fixtureImageTarget = FilePreviewTarget(
                    data: FixturePdf.make(), filename: "fixture-menu.pdf", kind: .pdf)
            }
        #endif
        // The session this screen is *about* stopped existing — deleted from the actions sheet
        // right here, or from another client. Without this the transcript and composer stay live
        // and typeable over a session that is gone: the header quietly empties, the title falls
        // back to "Session", and nothing says why or offers a way out.
        .onChange(of: currentSession == nil) { _, isGone in
            guard hasResolvedSession, isGone else { return }
            environment.router.dismissSession(id: sessionID)
        }
        .onChange(of: currentSession != nil) { _, exists in
            if exists { hasResolvedSession = true }
        }
        .onAppear {
            if currentSession != nil { hasResolvedSession = true }
        }
        // Routes the transcript's own live SSE `status` event into the session list the moment
        // it changes, so the list (and this header, which reads through the same store) reflect
        // it while this screen is open rather than waiting for the next sync — see
        // `TranscriptStore.liveStatus`'s doc comment. One mutator, one call site.
        .onChange(of: transcript.liveStatus[sessionID]) { _, newValue in
            guard let newValue else { return }
            sessions.applyLiveStatus(
                sessionId: sessionID, state: newValue.state, blocker: newValue.blocker,
                turnState: newValue.turnState, displayState: newValue.displayState,
                activityCounts: newValue.activityCounts,
                secretGrantable: newValue.secretGrantable, secretPrompt: newValue.secretPrompt,
                liveModel: newValue.liveModel, model: newValue.model, pendingModel: newValue.pendingModel,
                transfer: newValue.transfer, ultrafastModel: newValue.ultrafastModel, thinking: newValue.thinking,
                noMemory: newValue.noMemory, closedUnexpectedly: newValue.closedUnexpectedly,
                closedAt: newValue.closedAt, closeReason: newValue.closeReason,
                imagesAsText: newValue.imagesAsText
            )
        }
        .task {
            // The account's plan usage — not per-session, but this header is where the user is
            // already looking to decide whether to keep going or wait for the window to reset.
            await usageStore.poll()
        }
    }

    /// Everything on the screen but the steps beside it.
    private func column(_ connection: AppEnvironment.Connection) -> some View {
        VStack(spacing: 0) {
            headerStrip
            linksStrip
            movedBanner
            SessionBlockerBanner(
                sessionID: sessionID, sessionList: sessions, api: connection.apiClient,
                onOpenTerminal: { environment.router.push(.terminal(sessionID: sessionID)) })
            deliveryFailureBanner
            SessionItemsPin(sessionID: sessionID).readableColumn()
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { itemsPinHeight = $0 }
                .accessibilityHidden(stepsCover == .conversationAndCard)
            transcriptList(connection)
            OutboxBubbleStack(sessionID: sessionID).readableColumn()
            if showsVibeSignIn { VibeSessionSignInBanner() }
            guestMistralBanner
            Divider()
            if searchState.isActive {
                TranscriptSearchBar(state: searchState)
            } else {
                ComposerBar(sessionID: sessionID)
            }
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { screenWidth = $0 }
        // `.simultaneousGesture` rather than `.gesture`: this must never win exclusivity
        // over the transcript's own UIKit scroll/pan recognizers or a code block's
        // horizontal scroll — it only ever ADDS a recognizer alongside them. Restricted to
        // a drag that STARTS inside the trailing edge margin (`edgeSwipeWidth`), the way
        // iOS's own edge swipes work — that is what stops it from ever competing with a
        // code block's or table's horizontal scroll, which is dragged from wherever the
        // content is, essentially never from the literal screen edge. The width/height
        // thresholds on the drag itself are what keeps an ordinary vertical scroll from
        // satisfying it even when it does start in that margin.
        .simultaneousGesture(
            DragGesture(minimumDistance: 30)
                .onEnded { value in
                    guard value.startLocation.x > screenWidth - Self.edgeSwipeWidth,
                        value.translation.width < -70, abs(value.translation.height) < 60
                    else { return }
                    isPresentingArcMenu = true
                }
        )
    }

    private func transcriptList(_ connection: AppEnvironment.Connection) -> some View {
        TranscriptCollectionView(
            sessionID: sessionID, store: transcript, apiClient: connection.apiClient, settings: settings,
            outbox: outbox, requestFactory: connection.requestFactory, searchState: searchState,
            sessionItems: connection.sessionItems, drafts: drafts,
            initialJumpMessageID: initialJumpMessageID, jumpRequests: connection.transcriptJumps,
            persistedReadPosition: currentSession.map {
                PersistedReadPosition(
                    messageId: $0.readPositionMessageId, offsetPx: $0.readPositionOffsetPx,
                    atBottom: $0.readPositionAtBottom ?? false,
                    savedAt: $0.readPositionSavedAt.flatMap(IsoTimestamp.date(from:)))
            },
            onPullBackIntoComposer: { Task { await pullPendingBackIntoComposer() } },
            onForkMessage: forkOpener,
            hidesAnswerLabels: environment.capabilities.isGuest,
            view: transcriptView,
            turn: turn,
            steps: steps,
            openLines: steps.openLines
        )
        .accessibilityHidden(stepsCover != .nothing)
        .overlay { TranscriptLoadState(sessionID: sessionID) }
        .overlay(alignment: .top) { TranscriptOlderPageState(sessionID: sessionID) }
        .overlay(alignment: .bottom) { TranscriptStreamStallBanner(sessionID: sessionID) }
        .overlay(alignment: .top) { lookBackButton }
        .overlay { stepsSheet(connection) }
    }

    /// The screen with the steps beside it, which take their room from the conversation while they are open.
    private func besideSteps(_ column: some View, _ connection: AppEnvironment.Connection) -> some View {
        column
            .padding(.trailing, stepsRoom)
            .overlay(alignment: .trailing) { stepsPane(connection) }
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { fullWidth = $0 }
            .onChange(of: holdsStepsBeside, initial: true) { _, isBeside in steps.covers = !isBeside }
            .onChange(of: showsConversation) { _, shows in if !shows { steps.close() } }
            .onChange(of: steps.isOpen) { _, isOpen in if !isOpen { stepsAreTall = false } }
    }

    // MARK: - Header strip
    //
    // A `UINavigationBar` cannot carry a dot, a spinner, live tokens and a usage badge at once —
    // this strip is that placement decision, sitting below the bar with the plain nav title
    // (`navigationTitle` above) left to carry just the name.
    //
    // One line, always. Every figure is `fixedSize`d with a single line, so a number can never
    // wrap; when the strip runs out of room whole items drop instead, lowest value first: the
    // state's words (the dot or spinner already says it, and VoiceOver reads it from the
    // indicator), then the model name. Tokens, running agents/tasks and plan usage always stay.
    private var headerStrip: some View {
        Group {
            if let session = currentSession {
                VStack(alignment: .leading, spacing: 4) {
                    stripLine(session)
                    if let credit = speakingCredit(session) {
                        monthButton(credit)
                    }
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .font(PaiTypography.caption.font)
                .foregroundStyle(PaiPalette.Semantic.textMuted)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(PaiPalette.Semantic.panelBackground)
                // The month is read again when a reply ends.
                .task(id: isWorking(session)) {
                    if spendsMonth(session) { await environment.refreshOffer() }
                }
            }
        }
    }

    private func stripLine(_ session: Session) -> some View {
        ViewThatFits(in: .horizontal) {
            stripContent(session, showLabel: true, showModel: true)
            stripContent(session, showLabel: false, showModel: true)
            stripContent(session, showLabel: false, showModel: false)
            // Larger text than the line holds with the kind mark in it: the mark goes beneath.
            VStack(alignment: .leading, spacing: 4) {
                stripContent(session, showLabel: false, showModel: false, showKind: false)
                if let sign = session.kindMark, speakingCredit(session) == nil {
                    KindPill(sign: sign)
                }
            }
            // A line wider than the screen makes everything under it as wide. At the largest text sizes
            // the figures take as many lines as they need, otherwise they move closer.
            if dynamicTypeSize.isAccessibilitySize {
                NoteInlineFlowLayout(spacing: 12, lineSpacing: 4) {
                    stripState(session, showLabel: false, showKind: true)
                    stripFigures(session, showModel: false)
                }
                .lineLimit(1)
            } else {
                stripContent(session, showLabel: false, showModel: false, spacing: 6)
            }
        }
    }

    private func spendsMonth(_ session: Session) -> Bool {
        environment.capabilities.isGuest && session.kind == .ultrafast
    }

    private func speakingCredit(_ session: Session) -> GuestCreditDisplay? {
        guard spendsMonth(session), let credit = environment.offer.creditDisplay, credit.allowance.isMuchUsed else {
            return nil
        }
        return credit
    }

    private func monthButton(_ credit: GuestCreditDisplay) -> some View {
        Button {
            environment.router.push(.usage)
        } label: {
            CreditBadge(display: credit)
        }
        .buttonStyle(.plain)
    }

    /// Who started this session, that it is hidden, and the workers it started; nothing for an
    /// ordinary session.
    @ViewBuilder
    private var linksStrip: some View {
        if let session = currentSession {
            SessionLinksStrip(session: session, catalog: modelCatalog)
        }
    }

    /// A guest's Mistral session once the guests' share of the week is used up.
    @ViewBuilder
    private var guestMistralBanner: some View {
        if let session = currentSession {
            GuestMistralBannerView(
                session: session, live: transcript.liveStatus[sessionID], catalog: modelCatalog,
                startModel: settings.registry.startModel, refresh: { await loadModelCatalog() })
        }
    }

    /// Which plan's figures the header shows: the one the session's model draws on.
    private func planBadgeKind(_ session: Session) -> PlanBadgeKind {
        PlanBadgeKind(
            billing: SessionModelSwitch.billing(session, live: transcript.liveStatus[sessionID], catalog: modelCatalog))
    }

    /// One line above the transcript on a conversation that moved to another machine, with the
    /// way to its new copy.
    @ViewBuilder
    private var movedBanner: some View {
        if let session = currentSession, let targetId = session.transferredToSessionId {
            let target = sessions.session(withId: targetId)
            if let text = SessionMoved.bannerText(for: session, target: target, machines: machines.allMachines) {
                HStack(spacing: 10) {
                    Text(text)
                        .font(PaiTypography.caption.font)
                        .foregroundStyle(PaiPalette.Semantic.textMuted)
                    Spacer(minLength: 8)
                    Button("Open there") { environment.router.push(.session(id: targetId)) }
                        .font(PaiTypography.captionEmphasized.font)
                        .accessibilityIdentifier("moved-open-there")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(PaiPalette.Semantic.raisedSurface)
                .accessibilityIdentifier("moved-banner")
            }
        }
    }

    /// A send that failed for good must say so — a pending bubble and silence reads as working
    /// normally. The reason is the server's own (`last_error` on the status event); the terminal
    /// is where the cause usually shows, as on the web.
    @ViewBuilder
    private var deliveryFailureBanner: some View {
        if let reason = transcript.delivery(for: sessionID).failureReason {
            VStack(alignment: .leading, spacing: 4) {
                Text("Message not delivered")
                    .font(PaiTypography.bodyEmphasized.font)
                    .foregroundStyle(PaiPalette.Semantic.errorBannerText)
                Text(reason)
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.Semantic.errorText)
                // A guest is not steered to the terminal: nothing there helps with a refused send.
                if !environment.capabilities.isGuest {
                    Button("Open terminal") { environment.router.push(.terminal(sessionID: sessionID)) }
                        .font(PaiTypography.captionEmphasized.font)
                        .foregroundStyle(PaiPalette.Semantic.errorBannerText)
                        .accessibilityIdentifier("delivery-failure-open-terminal")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(PaiPalette.Semantic.errorBackground)
            .overlay(alignment: .bottom) {
                Rectangle().fill(PaiPalette.Semantic.errorBorder).frame(height: 1)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("delivery-failure-banner")
        }
    }

    private func stripContent(
        _ session: Session, showLabel: Bool, showModel: Bool, showKind: Bool = true, spacing: CGFloat = 10
    ) -> some View {
        HStack(spacing: spacing) {
            stripState(session, showLabel: showLabel, showKind: showKind)
            Spacer(minLength: spacing - 2)
            stripFigures(session, showModel: showModel)
        }
        .lineLimit(1)
    }

    @ViewBuilder
    private func stripState(_ session: Session, showLabel: Bool, showKind: Bool) -> some View {
        SessionStateIndicator(
            dotState: SessionListDomain.dotState(for: session), isWorking: isWorking(session)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(SessionListDomain.sessionLabel(for: session))
        if showLabel, let label = SessionListDomain.statusStripLabel(for: session, isWorking: isWorking(session)) {
            Text(label).fixedSize(horizontal: true, vertical: false)
        }
        // The month's sentence takes the mark's place once it speaks, on a line of its own.
        if showKind, let sign = session.kindMark, speakingCredit(session) == nil {
            KindPill(sign: sign)
        }
        if session.isNoMemory { NoMemoryPill() }
    }

    @ViewBuilder
    private func stripFigures(_ session: Session, showModel: Bool) -> some View {
        if let modelLabel = SessionModelSwitch.badgeLabel(
            session, live: transcript.liveStatus[sessionID], catalog: modelCatalog)
        {
            if showModel {
                modelBadge(modelLabel, session: session)
            } else if SessionModelSwitch.canSwitch(session) {
                // The narrowest layout drops the name but keeps the way into the picker.
                modelPickerButton {
                    Image(systemName: Sign.model.symbol).foregroundStyle(PaiPalette.Semantic.textFaint)
                }
                .accessibilityLabel("Model: \(modelLabel)")
                .accessibilityIdentifier("session-model-icon")
            }
        }

        Text(SessionListFormat.formatTokens(currentTokenCount(session)))
            .monospacedDigit()
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(PaiPalette.Semantic.textFaint)

        if let spend = transcript.hermesSpend[sessionID] {
            SpendCounter(spend: spend)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(PaiPalette.Semantic.textFaint)
        }

        // Same figures the web's chat header carries, in the same order: model,
        // tokens, what the session has running, then the plan windows.
        if let counts = currentActivityCounts(session), counts.agents > 0 || counts.tasks > 0 {
            ActivityBadges(counts: counts)
                .foregroundStyle(PaiPalette.Semantic.textFaint)
                .fixedSize(horizontal: true, vertical: false)
        }

        // A guest's ultra-fast chat spends their month instead of the plan.
        if !spendsMonth(session), let usage = usageStore.usage, planBadgeKind(session).shows(usage) {
            // Tapping the figure opens the Usage app, as the web's badge does. Which plan it
            // reads follows the session's model.
            Button {
                environment.router.push(.usage)
            } label: {
                PlanUsageBadge(usage: usage, kind: planBadgeKind(session))
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: true, vertical: false)
        }

        if let workingDir = session.workingDir, !workingDir.isEmpty {
            WorkingFolderButton(workingDir: workingDir)
                .foregroundStyle(PaiPalette.Semantic.textFaint)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    /// The model name, a button that opens the picker when the session has a process to switch.
    @ViewBuilder
    private func modelBadge(_ label: String, session: Session) -> some View {
        let text = Text(label)
            .foregroundStyle(PaiPalette.Semantic.textFaint)
            .fixedSize(horizontal: true, vertical: false)
        if SessionModelSwitch.canSwitch(session) {
            modelPickerButton { text }
                .accessibilityIdentifier("session-model-badge")
        } else {
            text.accessibilityIdentifier("session-model-badge")
        }
    }

    private var showsVibeSignIn: Bool {
        VibeSignInPredicates.sessionNeedsSignIn(
            model: currentSession?.model, models: modelCatalog.models, account: vibeAccount.account)
    }

    private func loadModelCatalog() async {
        guard let api = environment.connection?.apiClient else { return }
        if let response = try? await api.getSessionModels() { modelCatalog = SessionModelCatalog(response) }
    }

    /// A plain button that opens the model picker for this session.
    @ViewBuilder
    private func modelPickerButton<Label: View>(@ViewBuilder label: () -> Label) -> some View {
        if let connection = environment.connection {
            Button {
                modelSwitch = SessionModelSwitchStore(sessionId: sessionID, api: connection.apiClient)
                isPresentingModelPicker = true
            } label: {
                label()
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    /// The plus menu's "Undo send", from a pending bubble's own context menu: everything unsent
    /// for the session comes back, whichever bubble was tapped — the server already dropped the
    /// withdrawn rows from its own `pending_sends`, which the next status event reflects and is
    /// what makes the bubble disappear. One implementation (`OutboxStore.undoSend`) for both
    /// entries, so they can never disagree about when a text may be put back.
    private func pullPendingBackIntoComposer() async {
        let summary = await outbox.undoSend(sessionId: sessionID, drafts: drafts)
        if let text = summary.toast(announceNothing: false) { toasts.show(text) }
    }

    // MARK: - The two views, and the steps of folded work

    /// Whether this device reads its sessions as the conversation, with the work folded into lines.
    private var showsConversation: Bool {
        #if DEBUG
            if PaiFixtureLaunch.showsConversationOnly() { return true }
        #endif
        return settings.conversationOnly
    }

    /// Every message its own row, or the conversation; the former also while it is only looked at.
    private var transcriptView: TranscriptView {
        showsConversation && steps.look == nil ? .conversation : .everything
    }

    /// Out of a look at the full view the switch goes back to the conversation.
    private func toggleConversationOnly() {
        if steps.look != nil { return steps.endLook() }
        settings.setConversationOnly(!settings.conversationOnly)
    }

    /// From this width on an iPad's window holds the steps beside the conversation.
    private static let stepsBesideFrom: CGFloat = 1000

    private var sessionWidth: CGFloat { fullWidth ?? pageWidth ?? 0 }

    /// Whether steps stand beside the conversation here, rather than over it.
    private var holdsStepsBeside: Bool {
        DeviceKind.isPad && transcriptView == .conversation && sessionWidth >= Self.stepsBesideFrom
    }

    private var stepsRoom: CGFloat {
        guard holdsStepsBeside, steps.isOpen else { return 0 }
        return min(sessionWidth * 0.4, 640).rounded()
    }

    private func stepsPanel(_ shown: WorkStepsState.Steps, _ connection: AppEnvironment.Connection) -> WorkStepsPanel {
        WorkStepsPanel(
            sessionID: sessionID, state: steps, steps: shown, store: transcript, apiClient: connection.apiClient,
            searchState: searchState)
    }

    @ViewBuilder
    private func stepsPane(_ connection: AppEnvironment.Connection) -> some View {
        if stepsRoom > 0 {
            WorkStepsHost(state: steps) { (shown: WorkStepsState.Steps?) in
                if let shown { besideConversation(stepsPanel(shown, connection), connection) }
            }
            .frame(width: stepsRoom)
            .background(PaiPalette.Semantic.panelBackground.ignoresSafeArea(edges: .bottom))
            .overlay(alignment: .leading) {
                Rectangle().fill(PaiPalette.Semantic.borderDefault).frame(width: 1).ignoresSafeArea(edges: .bottom)
            }
        }
    }

    private func besideConversation(_ panel: WorkStepsPanel, _ connection: AppEnvironment.Connection) -> WorkStepsPanel
    {
        var panel = panel
        panel.onShowAnswer = { (messageID: Int) in
            steps.keep()
            connection.transcriptJumps.request(sessionID: sessionID, messageID: messageID)
        }
        return panel
    }

    private func stepsSheet(_ connection: AppEnvironment.Connection) -> some View {
        let hasPlace: Bool = !holdsStepsBeside && steps.look == nil
        return WorkStepsHost(state: steps) { (shown: WorkStepsState.Steps?) in
            ZStack {
                if hasPlace, let shown {
                    WorkStepsSheet(
                        panel: stepsPanel(shown, connection), isTall: $stepsAreTall, covered: $stepsCover,
                        cardHeight: itemsPinHeight,
                        onClose: { steps.close() }
                    )
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Coming up from the edge of the conversation, not over what stands below it.
        .mask { Rectangle().padding(.top, -itemsPinHeight - 40) }
        .animation(.snappy(duration: 0.25), value: steps.isOpen && steps.look == nil)
    }

    @ViewBuilder
    private var lookBackButton: some View {
        if steps.look != nil {
            Button {
                steps.endLook()
            } label: {
                Label("Back to the conversation", systemImage: "arrow.uturn.backward")
                    .font(PaiTypography.bodyEmphasized.font)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(PaiPalette.primary500, in: Capsule())
                    .shadow(radius: 3)
            }
            .buttonStyle(.plain)
            .padding(.top, 8)
            .accessibilityHint("Where you left it")
            .accessibilityIdentifier("work-steps-look-back")
        }
    }

    /// The transcript's own live SSE figure wins once it has reported anything for this session —
    /// same precedence as the token figure below — the session's own `displayState` (already kept
    /// in step by `applyLiveStatus` above) is the fallback for a screen just opened.
    private var turn: WorkLineState.Turn? {
        guard let session = currentSession else { return nil }
        if isWorking(session) { return .running }
        let state = transcript.liveStatus[sessionID]?.displayState ?? session.displayState
        return state == .blocked ? .waiting : .finished
    }

    private func isWorking(_ session: Session) -> Bool {
        if let displayState = transcript.liveStatus[sessionID]?.displayState {
            return displayState == .working
        }
        return SessionListDomain.isWorking(session)
    }

    /// The transcript's own live SSE figure wins once it has reported anything for this session;
    /// the session's own persisted count is the fallback for a screen just opened.
    private func currentTokenCount(_ session: Session) -> Int {
        transcript.sessionTokens[sessionID] ?? session.sessionTokens
    }

    /// Same precedence as the token figure: the live stream once it has said anything, the
    /// session's own last-known counts until then.
    private func currentActivityCounts(_ session: Session) -> ActivityCounts? {
        transcript.liveStatus[sessionID]?.activityCounts ?? session.activityCounts
    }

    private func openSearchAfterActions() {
        guard searchesAfterActions else { return }
        searchesAfterActions = false
        searchState.open()
    }

    /// Opens "From this message" for a message, or `nil` when this session does not offer it.
    private var forkOpener: ((Int) -> Void)? {
        guard let session = currentSession, MessageFork.isOffered(for: session, models: modelCatalog.models) else {
            return nil
        }
        return { (messageId: Int) in forkTarget = MessageForkTarget(messageId: messageId) }
    }

    private var currentSession: Session? {
        sessions.session(withId: sessionID)
    }

    private var navigationTitle: String {
        // Searched, not just synced: a search result older than the loaded pages is not in the
        // synced list at all, and looking only there titles it "Session".
        guard let session = currentSession else { return "Session" }
        return SessionListDomain.sessionHeaderTitle(for: session)
    }
}

/// Says why the transcript is empty, when it is empty for a reason.
///
/// A failed load, a load still in flight and a conversation with nothing in it all draw the same
/// blank list, so the window's own `bootstrapping`/`bootstrapError` are the only things that can
/// tell them apart — and a screen that cannot tell them apart is confidently wrong rather than
/// honestly unsure, which is the worse of the two.
///
/// Renders nothing at all once messages exist, so it costs the common case nothing.
private struct TranscriptLoadState: View {
    @Environment(TranscriptStore.self) private var transcript
    @Environment(AppEnvironment.self) private var environment
    let sessionID: String

    var body: some View {
        let window = transcript.window(for: sessionID)
        if TranscriptStore.hasDisplayableMessage(transcript.messages[sessionID] ?? []) {
            EmptyView()
        } else if let error = window.bootstrapError {
            ContentUnavailableView {
                Label("Couldn't load this conversation", systemImage: Sign.warning.outline)
            } description: {
                Text(error)
            }
            .accessibilityIdentifier("transcript-load-error")
        } else if window.bootstrapping {
            ProgressView().accessibilityIdentifier("transcript-loading")
        } else if window.bootstrapped {
            ContentUnavailableView(
                "No messages yet", systemImage: Sign.session.symbol,
                description: Text("Anything you send will appear here."))
        }
    }
}

/// The counterpart to `TranscriptLoadState` for the other end of the window — paging in older
/// history rather than the initial load. `window.loadingOlder`/`olderError` were written
/// faithfully by the paging path and read by nothing, so scrolling up showed no indication a
/// fetch was in flight and, on failure, no indication it had stopped — indistinguishable from
/// having reached the true beginning of the conversation either way.
///
/// Pinned to the top edge and deliberately outside the collection view itself: a supplementary
/// header there would need its own height in the row-measurement/anchoring arithmetic the
/// anchoring rules govern, and nothing here needs to move a single row to say what is
/// happening above the reader's current position. No retry action — `checkOlderPageTrigger()`
/// already retries the next time the reader scrolls back near the top, which the error text says
/// plainly rather than duplicating with a button that would do the same thing.
private struct TranscriptOlderPageState: View {
    @Environment(TranscriptStore.self) private var transcript
    let sessionID: String

    var body: some View {
        let window = transcript.window(for: sessionID)
        if window.loadingOlder {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Loading earlier messages…")
            }
            .font(PaiTypography.caption.font)
            .foregroundStyle(PaiPalette.Semantic.textMuted)
            .padding(.vertical, 6)
            .padding(.horizontal, 12)
            .background(.bar, in: Capsule())
            .padding(.top, 8)
            .accessibilityIdentifier("transcript-older-loading")
        } else if let error = window.olderError {
            HStack(spacing: 6) {
                Image(systemName: Sign.warning.outline)
                Text("Couldn't load earlier messages: \(error). Scroll up to try again.")
            }
            .font(PaiTypography.caption.font)
            .foregroundStyle(PaiPalette.Semantic.errorText)
            .padding(.vertical, 6)
            .padding(.horizontal, 12)
            .background(.bar, in: Capsule())
            .padding(.top, 8)
            .accessibilityIdentifier("transcript-older-error")
        }
    }
}

/// Warns when the transcript's SSE connection sits open and silent while a turn is still expected
/// to produce output — the counterpart to `TerminalScreen`'s status dot, shown only when there is
/// something worth saying rather than as a permanent bar, since the common case (connected,
/// flowing, or genuinely idle between turns) needs no comment. `isProcessing` is what makes this
/// safe to call a stall rather than a guess: without it, a quiet session with nothing to say would
/// read identically to a stream that has gone silent mid-turn.
///
/// An overlay on the transcript, not a sibling row in its `VStack` — a sibling resizes the
/// collection view every time the banner appears or disappears, which is exactly the kind of
/// content jump a transcript must never show. An overlay never changes the collection
/// view's own frame, so toggling this costs nothing there regardless of how the threshold below
/// is tuned. `.background(.bar)` is load-bearing now that this floats over scrollable content
/// rather than sitting in its own row with the page ground already behind it.
private struct TranscriptStreamStallBanner: View {
    @Environment(TranscriptStore.self) private var transcript
    let sessionID: String

    /// The backend pings every `SSE_PING_INTERVAL` (15s, `pai_cloud/api.py`, shared by the
    /// transcript and terminal generators) purely to keep the connection alive — a healthy
    /// stream is normally silent between pings, so `idleThreshold` sits just under one interval
    /// and `stallThreshold` clears a full interval plus slack for network jitter. Tuning either
    /// number down has to survive missing at most one ping on an otherwise healthy connection,
    /// or the banner flaps on a schedule instead of only when something is actually wrong —
    /// independent of `TerminalScreen`'s own thresholds, since the two streams are separate
    /// connections and there is no reason their timing has to match.
    private static let idleThreshold: TimeInterval = 12
    private static let stallThreshold: TimeInterval = 30

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let text = message(now: context.date) {
                HStack(spacing: 6) {
                    Image(systemName: "wifi.exclamationmark")
                    Text(text)
                }
                .font(PaiTypography.caption.font)
                .foregroundStyle(PaiPalette.amber500)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.bar)
                .accessibilityIdentifier("transcript-stream-stall-banner")
            }
        }
    }

    private func message(now: Date) -> String? {
        guard transcript.isProcessing(for: sessionID) else { return nil }
        let state = transcript.sseActivity(for: sessionID).state(
            now: now, idleThreshold: Self.idleThreshold, stallThreshold: Self.stallThreshold)
        guard case .stalled(let elapsed) = state else { return nil }
        let seconds = Int(elapsed.rounded())
        return "No updates for \(seconds)s — still working?"
    }
}
