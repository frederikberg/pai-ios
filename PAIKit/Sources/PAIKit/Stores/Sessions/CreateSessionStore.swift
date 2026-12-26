import Foundation
import Observation

/// The narrow slice of `PaiApiClient` this store needs. Sending the first message is not part of
/// it: that goes through ``OutboxStore``, which owns the request.
public protocol CreateSessionApiClient: Sendable {
    func getSessionTypes() async throws -> [SessionType]
    func getSessionModels() async throws -> SessionModelsResponse
}

extension PaiApiClient: CreateSessionApiClient {}

/// Swift port of the New Session screen's launch-choice state: `pai-cloud/web/src/components/
/// NewSessionView.tsx`'s machine/session-type wiring, `SessionTypePicker.tsx`'s preselect effect,
/// and `stores/session.ts`'s `createSession`.
///
/// **Does not own composer text or attachments, and does not itself write to the server.**
/// `selectedSessionTypeId`/`workingDir` below are this screen's in-memory picker state; the view
/// mirrors every change into `DraftStore`'s `DraftKey.newSession` entry, the same object holding
/// the composer text and debounced through the same 700ms `PUT` — one shared writer for the whole
/// `new` draft, not this store racing the text half for the same server row. `selectedMachine` is
/// the one choice that is never mirrored: see `reset()`.
@MainActor
@Observable
public final class CreateSessionStore {
    /// Preselected ahead of every configured type, and written into the choice rather than merely
    /// displayed — the server's own default for an omitted `session_type` is the first ConfigMap
    /// entry (`home`), which happens to be this value too. Guards the regression
    /// `SessionTypePicker.tsx` documents: showing one type selected while the request that would
    /// actually fire launches another. Deliberately a SEPARATE constant from `fastSessionTypeId`
    /// below — the two used to share one value, but "what shows preselected" and "what counts as
    /// the fast sandbox" are different questions, and `isFastSelected` must keep answering the
    /// second one regardless of which type this screen defaults to.
    public static let preselectedSessionTypeId = "home"

    /// The fast sandbox's own id — what `isFastSelected` checks against, kept apart from
    /// `preselectedSessionTypeId` so a future change to the default never silently breaks the
    /// fast-specific UI (`resolvedModel`/`resolvedThinking` below, the fast caption in
    /// `ModelPickerSheet`) that has nothing to do with what the screen shows first.
    public nonisolated static let fastSessionTypeId = "fast"

    /// The pod-resident worker's own id — what `isUltrafastSelected` checks against. Unlike
    /// `fastSessionTypeId` it is never a ConfigMap entry: it is offered the same way `fast` is,
    /// through `get_selectable_session_types`'s own built-ins, once the backend registers it.
    public static let ultrafastSessionTypeId = "ultrafast"

    /// Session types built into the pod rather than the ConfigMap (see
    /// `backend/src/pai_cloud/config.py`'s `WEBSEARCH_SESSION_TYPE_ID`) sink under Custom rather
    /// than sitting at the top level next to home and fast, so the top-level
    /// list stays short as environments are added, and Custom's directory browser gets a section
    /// below Favourites listing these instead. A deny list rather than an allow list, mirroring
    /// the web's own `sessionTypes.ts` exactly: every ConfigMap-defined type (not just `home`)
    /// stays at the top level automatically, so adding a second one there needs no change here.
    public static let sunkSessionTypeIds: Set<String> = ["websearch", "web", "confined"]

    /// Never offered as something to start, top-level or sunk — mirrors the web's
    /// `EXCLUDED_SESSION_TYPE_IDS`. `supervisor` is an internal conversation kind attached from a
    /// session's own menu; a pill for it here would let it be launched as an ordinary session,
    /// defeating "opened only from the session it watches".
    public static let excludedSessionTypeIds: Set<String> = ["supervisor"]

    /// `claude --model` aliases the picker offers, in display order. Mirrors the web's shared
    /// `ModelSelect.tsx` `MODEL_OPTIONS` — short aliases only, so there is no id table here to
    /// fall out of date as Anthropic reassigns what each tier resolves to. Also the model-only
    /// pickers that have no thinking dimension of their own (`SupervisionView`, the scheduler's
    /// `TaskEditorView`) — the model + thinking picker below reads it for display labels only,
    /// never for which models actually exist (that always comes from `sessionModels`).
    public nonisolated static let modelOptions: [(id: String?, label: String)] = [
        (nil, "Default"), ("haiku", "Haiku"), ("sonnet", "Sonnet"), ("opus", "Opus"), ("fable", "Fable"),
    ]

    /// Presentation only — the set of levels a model actually accepts always comes from
    /// `sessionModels` below (`GET /api/session-models`), never from this map. A level this map
    /// doesn't know falls back to its own id rather than disappearing.
    public static let effortLevelLabels: [String: String] = [
        "none": "No thinking", "low": "Low", "medium": "Medium", "high": "High", "xhigh": "Extra High", "max": "Max",
        "off": "Off",
    ]

    /// `modelOptions` above, keyed for a lookup by id — every real alias (`Default`'s `nil` id
    /// dropped, since that case is spelled out at each call site instead).
    public static let modelDisplayLabels: [String: String] = Dictionary(
        uniqueKeysWithValues: modelOptions.compactMap { option in option.id.map { ($0, option.label) } })

    /// A guest chooses a folder beside their type rather than instead of it, and a type the server
    /// no longer offers them is dropped.
    public var isGuest = false

    public private(set) var selectedMachine: String
    /// `nil` until preselection or an explicit choice has run — never left displaying a type the
    /// create request would not actually send.
    public private(set) var selectedSessionTypeId: String?
    public private(set) var workingDir: String?
    public private(set) var selectedModel: String?
    /// A `claude --effort` level — only meaningful alongside `selectedModel`. `nil` lets Claude
    /// Code pick the plan's own default.
    public private(set) var selectedThinking: String?
    /// Whether the next session is a no-memory one: nothing of it reaches PAI memory and it is
    /// deleted when it closes. Independent of the model and thinking choices, and fixed at
    /// creation. Never offered together with a model that keeps its own history (`noMemoryOk`),
    /// which PAI cannot delete.
    public private(set) var noMemory = false
    /// Every `claude --model` alias and the `claude --effort` levels it supports — the model
    /// picker's own data, fetched once by `start()` so it never hand-mirrors
    /// `config.SESSION_MODEL_EFFORT_LEVELS`.
    public private(set) var sessionModels: [SessionModelInfo] = []
    /// The name a session with no pick starts on, from the same response; `nil` from a server that
    /// does not say.
    public private(set) var serverDefaultModel: String?
    /// What the fast sandbox launches with when nothing is chosen — read from `start()`'s own
    /// `GET /api/session-models` rather than hardcoded, so the picker never drifts from
    /// `agent/src/fast-sandbox.ts`'s actual default. These two are only what shows before that
    /// first fetch lands.
    public private(set) var fastDefaultModel = "sonnet"
    public private(set) var fastDefaultThinking = "low"
    /// What an ultra-fast session may pick, from the same response; `nil` before it lands.
    public private(set) var ultrafastCatalog: UltraFastCatalog?
    /// The picker's groups in the server's order, whether the Mistral plan is on offer and what a new
    /// session starts on for this person, from the same response; `nil` from a server that predates them.
    public private(set) var modelGroups: [SessionModelGroup]?
    public private(set) var mistralOffer: MistralOffer?
    public private(set) var startChoice: SessionStartChoice?

    /// Whether `selectedSessionTypeId` is the fast sandbox — the one type whose launch defaults
    /// to a model and thinking level of its own rather than the plan's.
    public var isFastSelected: Bool { selectedSessionTypeId == Self.fastSessionTypeId }

    /// Whether `selectedSessionTypeId` is the pod-resident worker — no Claude credential, a
    /// model catalogue of its own, and photos as the only attachments.
    public var isUltrafastSelected: Bool { selectedSessionTypeId == Self.ultrafastSessionTypeId }

    /// The chosen model's entry; `nil` for Default and for an id the catalogue does not list.
    private var selectedEntry: SessionModelInfo? {
        guard let selectedModel else { return nil }
        return sessionModels.first { $0.id == selectedModel }
    }

    /// Whether the chosen model entry is another engine's route (Hermes, Vibe), which keeps the
    /// ordinary composer, files and model picker. A model the catalogue does not list reads off
    /// its id prefix.
    public var isOtherEngineModelSelected: Bool {
        guard let selectedModel else { return false }
        return (selectedEntry?.engine ?? SessionModelInfo.engine(forId: selectedModel)) != SessionModelInfo.claudeEngine
    }

    /// Whether a signed-out Claude stops the selected type and model from starting. Ultra-fast
    /// and a model that needs no Claude credential (Hermes, Vibe) start without it.
    public func signInBlocksStart(_ auth: ClaudeAuth) -> Bool {
        guard ClaudeAuthPredicates.needsSignIn(auth), !isUltrafastSelected else { return false }
        guard let selectedModel else { return true }
        return selectedEntry?.needsClaudeSignIn
            ?? (SessionModelInfo.engine(forId: selectedModel) == SessionModelInfo.claudeEngine)
    }

    /// Which plan's figures the screen's badge shows: the chosen model's own. Default and an
    /// ultra-fast choice read as the Claude plan.
    public var planBadgeKind: PlanBadgeKind {
        PlanBadgeKind(billing: isUltrafastSelected ? nil : selectedEntry?.billing)
    }

    /// What will actually launch if nothing more is chosen — an explicit selection always wins;
    /// unset falls back to the fast sandbox's own default on a fast session, and to the plan's
    /// own default (`nil`) everywhere else. For display only: leaving this untouched still sends
    /// no flag, exactly as before this picker offered a fast session any choice at all.
    public var resolvedModel: String? { selectedModel ?? defaultModel }
    public var resolvedThinking: String? {
        selectedThinking ?? (resolvedModel == defaultModel ? defaultThinking : nil)
    }
    private var defaultModel: String? {
        isUltrafastSelected ? ultrafastCatalog?.defaultModel : (isFastSelected ? fastDefaultModel : nil)
    }
    private var defaultThinking: String? {
        isUltrafastSelected ? ultrafastCatalog?.defaultThinking : (isFastSelected ? fastDefaultThinking : nil)
    }
    /// The picker's models: ultra-fast's wire ids, or the launch aliases plus the entries of other
    /// engines that name the selected session type. Those run on the VM only, so another machine
    /// offers the Claude aliases alone.
    public var pickerModels: [SessionModelInfo] {
        guard isUltrafastSelected else { return sessionModels.filter(isOffered) }
        return (ultrafastCatalog?.models ?? []).map {
            SessionModelInfo(id: $0.id, effortLevels: $0.effortLevels, label: $0.pickerLabel)
        }
    }

    private func isOffered(_ model: SessionModelInfo) -> Bool {
        guard model.restrictsSessionTypes else { return true }
        return selectedMachine == MachineStore.defaultMachineSlug && model.fits(sessionType: selectedSessionTypeId)
    }

    /// An entry that keeps its own history stays listed while no memory is on but cannot be chosen:
    /// it is out of reach of the delete. A Mistral plan model stays listed while the plan is not on
    /// offer (signed out, the guests' share used up), with the group saying why.
    public func isModelDisabled(_ model: SessionModelInfo) -> Bool {
        (noMemory && !model.allowsNoMemory) || !ModelPickerSections.isOffered(model, offer: mistralOffer)
    }

    /// The picker's models under the server's group headers; an ultra-fast pick is laid out by
    /// payer instead (``ultrafastSections``).
    public var pickerSections: [ModelPickerSection] {
        ModelPickerSections.make(models: pickerModels, groups: modelGroups, offer: mistralOffer)
    }

    /// The ultra-fast models grouped by who pays, in the server's order.
    public var ultrafastSections: [UltraFastSection] { ultrafastCatalog?.sections ?? [] }

    /// The entry of the chosen model, as a single line names the choice (`Kimi K2.6 · INF`): what the
    /// New Session button and the explanation under the picker read.
    public var selectedEntryForDisplay: SessionModelInfo? { isUltrafastSelected ? nil : selectedEntry }

    /// The model and thinking level this person's new sessions open on, when the server says it can
    /// start right now and this screen's own type and machine offer it.
    public struct StartSelection: Equatable, Sendable {
        public let model: String
        public let thinking: String?
    }

    /// What ``applyStartChoice()`` would select now.
    public var startSelection: StartSelection? {
        guard let start = startChoice, start.available, let model = start.model, !isUltrafastSelected,
            let entry = pickerModels.first(where: { $0.id == model }), !isModelDisabled(entry)
        else { return nil }
        let thinking = start.thinking.flatMap { entry.effortLevels.contains($0) ? $0 : nil }
        return StartSelection(model: model, thinking: thinking)
    }

    /// Selects the start model for a fresh opening and answers what it selected, so the caller can
    /// mirror it into the draft. Nothing is selected when something already is.
    @discardableResult
    public func applyStartChoice() -> StartSelection? {
        guard selectedModel == nil, let selection = startSelection else { return nil }
        selectModel(selection.model)
        selectThinking(selection.thinking)
        return selection
    }

    /// The line beside the picker when the person's start model cannot start right now and nothing
    /// else was chosen: the server's words (`… is not available right now, starting on Default.`).
    public var startNote: String? {
        guard selectedModel == nil, !isUltrafastSelected, let start = startChoice, !start.available else { return nil }
        return start.note
    }

    public func modelLabel(_ id: String) -> String {
        if isUltrafastSelected {
            return ultrafastCatalog?.models.first { $0.id == id }?.displayName ?? UltraFastModelInfo.label(for: id)
        }
        let entry = sessionModels.first { $0.id == id }
        return entry?.pickerLabel ?? Self.modelDisplayLabels[id] ?? id
    }

    /// What the New Session button reads for a model: the server's badge words for another engine's
    /// route (`Kimi K2.6 · INF`), which name what the plain label leaves out; the row's label otherwise.
    public func chosenModelLabel(_ id: String) -> String {
        if !isUltrafastSelected, let chosen = sessionModels.first(where: { $0.id == id })?.chosenLabel { return chosen }
        return modelLabel(id)
    }

    /// The "Default" row of a Claude session's picker: with the version it starts on once the
    /// server names one (`Default · Opus 5.6`), else the bare word. API sessions and a server
    /// that sends no version keep "Default".
    public var defaultRowLabel: String {
        let catalog = SessionModelCatalog(models: sessionModels, defaultModel: serverDefaultModel)
        guard !isUltrafastSelected, let version = catalog.defaultVersionLabel else { return "Default" }
        return "Default · \(version)"
    }
    /// The effort levels the currently active model accepts — empty for "Default" (no model
    /// resolved) or for a model that declares none of its own.
    public var effortLevelsForResolvedModel: [String] {
        guard let resolvedModel else { return [] }
        return pickerModels.first { $0.id == resolvedModel }?.effortLevels ?? []
    }

    /// The legacy flat `/api/session-types` list — a fallback for `selectedMachine ==
    /// MachineStore.defaultMachineSlug` only, for a deployment that predates `/api/agents`.
    private var globalSessionTypes: [SessionType] = []
    private let machines: MachineStore
    private let api: CreateSessionApiClient

    public init(machines: MachineStore, api: CreateSessionApiClient) {
        self.machines = machines
        self.selectedMachine = MachineStore.defaultMachineSlug
        self.api = api
    }

    // MARK: - The view's surface

    /// The per-machine list wins; the flat legacy list is a fallback only for the default
    /// machine. A non-default machine reporting no list of its own yields an empty array —
    /// matching the web, where that also hides the Custom pill, since there is nothing to pick.
    public var availableSessionTypes: [SessionType] {
        if let machine = machines.machines.first(where: { $0.slug == selectedMachine }) {
            return machine.sessionTypes
        }
        return selectedMachine == MachineStore.defaultMachineSlug ? globalSessionTypes : []
    }

    /// The top-level picker's own pills — see `sunkSessionTypeIds`'s doc comment.
    public var primarySessionTypes: [SessionType] {
        availableSessionTypes.filter {
            !Self.sunkSessionTypeIds.contains($0.id) && !Self.excludedSessionTypeIds.contains($0.id)
        }
    }

    /// Everything else a machine offers, shown inside the Custom directory browser below its
    /// favourites rather than at the top level.
    public var environmentSessionTypes: [SessionType] {
        availableSessionTypes.filter {
            Self.sunkSessionTypeIds.contains($0.id) && !Self.excludedSessionTypeIds.contains($0.id)
        }
    }

    /// Resets to a fresh visit's state. The machine choice is deliberately never remembered
    /// between visits — "a sticky choice is how a session ends up on the wrong machine a week
    /// after the reason for picking the laptop is forgotten" (`AgentPicker.tsx`).
    public func reset() {
        selectedMachine = MachineStore.defaultMachineSlug
        selectedSessionTypeId = nil
        workingDir = nil
        noMemory = false
    }

    /// Loads the legacy global session-type list and applies the initial preselection. Call once
    /// when the screen appears.
    public func start() async {
        globalSessionTypes = (try? await api.getSessionTypes()) ?? globalSessionTypes
        await reloadModels()
        applyPreselectionIfNeeded()
    }

    /// Reads the model catalogue again: the picker's entries follow the Mistral sign-in.
    public func reloadModels() async {
        if let response = try? await api.getSessionModels() {
            sessionModels = response.models
            serverDefaultModel = response.defaultModel
            fastDefaultModel = response.fastDefaultModel
            fastDefaultThinking = response.fastDefaultThinking
            ultrafastCatalog = response.ultrafast
            modelGroups = response.groups
            mistralOffer = response.mistralOffer
            startChoice = response.start
        }
    }

    // MARK: - What an opening starts on

    /// Puts the kind and folder of one opening of the screen in place, after ``start()``.
    ///
    /// `asked` (a tile, a control, a shortcut, a link) wins and keeps whatever text is there. Else
    /// the draft's choices come back only while the draft holds something: unsent text, an
    /// attachment, or what `holdsMore` names (a staged file, a running take, things going along).
    /// Otherwise the opening starts on the default kind with no folder, whatever an earlier one
    /// left behind. That reset is this screen's own default and is never written to the server.
    public func open(drafts: DraftStore, asked: String?, holdsMore: Bool) {
        let persisted = drafts.draft(for: DraftKey.newSession)
        if let asked {
            selectWorkingDir(nil)
            selectSessionType(asked)
            dropUnofferedType()
            drafts.selectWorkingDir(nil)
            if let selectedSessionTypeId { drafts.selectSessionType(selectedSessionTypeId) }
            return
        }
        let holdsSomething =
            holdsMore || !persisted.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !persisted.attachments.isEmpty
        if holdsSomething {
            restore(persisted, drafts: drafts)
            return
        }
        workingDir = nil
        selectedSessionTypeId = nil
        selectedModel = nil
        selectedThinking = nil
        applyPreselectionIfNeeded()
        drafts.applyDefaults {
            $0.sessionType = nil
            $0.workingDir = nil
        }
    }

    /// The draft's choices over the preselection. A directory implies the Custom type
    /// (``selectWorkingDir(_:)`` sets both), so it is enough on its own.
    private func restore(_ persisted: DraftEntry, drafts: DraftStore) {
        guard isGuest else {
            if let workingDir = persisted.workingDir {
                selectWorkingDir(workingDir)
            } else if let sessionType = persisted.sessionType {
                selectSessionType(sessionType)
            }
            return
        }
        // A guest's folder sits beside their type, and a type they are not offered (ultra-fast
        // switched off since it was chosen) gives way to their own chat.
        if let sessionType = persisted.sessionType { selectSessionType(sessionType) }
        if let workingDir = persisted.workingDir { selectWorkingDir(workingDir) }
        dropUnofferedType()
        guard let id = selectedSessionTypeId, persisted.sessionType != nil, id != persisted.sessionType else {
            return
        }
        drafts.selectSessionType(id)
    }

    /// Call again whenever `MachineStore.machines` may have just changed. This store has no
    /// reactive dependency on that one — nothing here re-derives the preselection on its own —
    /// so a caller that refreshes machines after `start()` (the ordinary case: machines arrive
    /// from their own poll) is responsible for calling this again once they do.
    public func applyPreselectionIfNeeded() {
        guard selectedSessionTypeId == nil, !availableSessionTypes.isEmpty else { return }
        let preselected =
            availableSessionTypes.first { $0.id == Self.preselectedSessionTypeId } ?? availableSessionTypes[0]
        selectedSessionTypeId = preselected.id
    }

    /// Changing the machine clears both other choices: each machine's type list is its own (ids
    /// can coincide across unrelated types), and a browsed directory is a `/home/frederik/...`
    /// path meaning a different tree per machine — carrying one over would drop a
    /// `bypassPermissions` session into the wrong machine's checkout. Re-admits the preselect
    /// rule immediately, for the new machine's own types.
    public func selectMachine(_ slug: String) {
        selectedMachine = slug
        workingDir = nil
        selectedSessionTypeId = nil
        applyPreselectionIfNeeded()
        // A route of another engine runs on the VM only.
        if let entry = selectedEntry, !isOffered(entry) {
            selectedModel = nil
            selectedThinking = nil
        }
    }

    /// Any type but Custom drops a previously browsed directory: the directory is what makes a
    /// session custom, and a create carrying one launches there whatever type it names.
    public func selectSessionType(_ id: String) {
        // Ultra-fast names its models by wire id and the others by alias, so a choice never
        // crosses between them.
        if (id == Self.ultrafastSessionTypeId) != isUltrafastSelected {
            selectedModel = nil
            selectedThinking = nil
        }
        // An entry only starts on the types it names.
        if let entry = selectedEntry, entry.restrictsSessionTypes, !entry.fits(sessionType: id) {
            selectedModel = nil
            selectedThinking = nil
        }
        selectedSessionTypeId = id
        if id != "custom" { workingDir = nil }
    }

    /// Drops a chosen type a guest is not offered (switched off, or a shortcut naming another
    /// person's), which leaves their own chat preselected.
    public func dropUnofferedType() {
        guard isGuest, let id = selectedSessionTypeId, !availableSessionTypes.isEmpty,
            !availableSessionTypes.contains(where: { $0.id == id })
        else { return }
        selectedSessionTypeId = nil
        workingDir = nil
        selectedModel = nil
        selectedThinking = nil
        applyPreselectionIfNeeded()
    }

    public func selectModel(_ id: String?) {
        selectedModel = id
        // The set of thinking levels a model accepts is a property of that model
        // (`sessionModels`), so a level chosen for the previous one is not necessarily valid for
        // this one — clear it rather than risk sending a combination the launch would reject.
        selectedThinking = nil
    }

    public func selectThinking(_ id: String?) {
        selectedThinking = id
    }

    /// Turning it on drops a chosen model that cannot run no-memory, since the combination is refused.
    public func selectNoMemory(_ on: Bool) {
        noMemory = on
        if on, let entry = selectedEntry, !entry.allowsNoMemory {
            selectedModel = nil
            selectedThinking = nil
        }
    }

    /// A chosen directory is what makes a session custom, so the two always move together.
    /// `nil` (Cancel, or an explicit Clear) drops back to no type, which immediately re-admits
    /// the preselect rule to choose `fast`/the first type again.
    public func selectWorkingDir(_ path: String?) {
        if isGuest {
            // A folder is picked inside the namespace; the type stays the namespace's.
            if path != nil, isUltrafastSelected || selectedSessionTypeId == nil {
                selectedSessionTypeId = nil
                applyPreselectionIfNeeded()
            }
            workingDir = path
            return
        }
        workingDir = path
        selectedSessionTypeId = path != nil ? "custom" : nil
        applyPreselectionIfNeeded()
    }

    /// Follows the type and folder of the New Session draft when something other than this screen's
    /// own pickers changed them: a report that joins the message brings its folder or space, and
    /// taking it off takes that out again.
    public func adopt(sessionType: String?, workingDir: String?) {
        if isGuest {
            if let sessionType { selectSessionType(sessionType) }
            self.workingDir = workingDir
        } else if let workingDir {
            selectWorkingDir(workingDir)
        } else if let sessionType {
            selectSessionType(sessionType)
        } else {
            selectWorkingDir(nil)
        }
    }

    /// Hands the first message to `outbox` and returns at once.
    ///
    /// **Nothing here waits for the network**, and that is the contract rather than an
    /// optimisation: the entry is on disk before this returns, so the send is already durable,
    /// and the session it creates arrives later on the outbox's own worker. What happens then —
    /// the row, and the id reaching the screen that composed it — is
    /// ``OutboxStore/installHandover(drafts:sessions:handoff:)``'s, which is the only place that knows a
    /// send has landed. Mirrors `MessageInput.tsx`'s `handleSend`: enqueue, clear the composer,
    /// and let the queue deliver it whenever the link allows.
    ///
    /// 🚨 **Do not make this await the entry's own terminal state.** It reads like the tidier
    /// shape and cannot work: the handover retires an entry the instant it is sent, so a caller
    /// polling `outbox.entries` for its own entry finds it gone rather than `.sent` — a created
    /// session, and no caller left to open it. Offline it is worse still: an await with nothing
    /// on screen to say the message was kept. What the reader sees while a send waits is
    /// ``OutboxStore/newSessionEntries()``, drawn as bubbles on the screen that composed it.
    ///
    /// `drafts`, when given, has its new-session text emptied once the entry is on disk — and
    /// **only the text**. The uploaded attachments stay on the server's draft until the create
    /// request names them: a `DELETE` of the draft removes them, and the request that claims them
    /// is asynchronous, queued behind the network and retried after a failure, so a discard issued
    /// here lands first and the session starts without its files. The backend empties the draft
    /// itself when the create lands.
    public func enqueueSend(
        message: String, files: [PaiFileUpload] = [], draftAttachmentIds: [String] = [],
        supersededUploadIds: [String] = [], outbox: OutboxStore,
        drafts: DraftStore? = nil, clientMessageId: String = UUID().uuidString, heldTake: HeldTake? = nil,
        fromReport: String? = nil, namespace: String? = nil
    ) {
        let inlineFiles = files.map { file in
            OutboxInlineFile(localId: UUID().uuidString, filename: file.filename, mimeType: file.mimeType)
        }
        let inlineFileData = Dictionary(
            uniqueKeysWithValues: zip(inlineFiles.map(\.localId), files.map(\.data)))
        // An ultra-fast session takes no directory and only its own models — the backend refuses
        // anything else, so a previous visit's choice must never reach the request.
        let keepsChoice =
            !isUltrafastSelected || ultrafastCatalog?.models.contains { $0.id == selectedModel } == true
        outbox.enqueue(
            OutboxEntry(
                clientMessageId: clientMessageId,
                target: .newSession(
                    agent: selectedMachine, sessionType: selectedSessionTypeId,
                    workingDir: isUltrafastSelected ? nil : workingDir,
                    model: keepsChoice ? selectedModel : nil,
                    thinking: keepsChoice ? selectedThinking : nil),
                text: message, draftAttachmentIds: draftAttachmentIds, inlineFiles: inlineFiles,
                supersededUploadIds: supersededUploadIds, heldTake: heldTake, noMemory: noMemory ? true : nil,
                fromReport: fromReport, namespace: isGuest && isUltrafastSelected ? namespace : nil,
                returnsTextOnRefusal: isGuest && isUltrafastSelected ? true : nil
            ),
            inlineFileData: inlineFileData)
        drafts?.clearAfterSend(key: DraftKey.newSession)
    }
}
