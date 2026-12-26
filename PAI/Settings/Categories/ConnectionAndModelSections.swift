import PAIKit
import SwiftUI

/// The services PAI calls and the keys it calls them with: models, speech, search and the Claude
/// login. One card per service, each with its address, where its key comes from, a status, what
/// uses it and a one-call test. A key is held encrypted on the server and never shown again.
struct ProvidersSections: View {
    let settings: SettingsStore

    var body: some View {
        ConnectionCards(
            settings: settings, kinds: [.model, .speech, .search, .subscription])
        VibeAccountCard(store: settings.vibeAccount, connections: settings.connections)
        RegistryPlaceholder(store: settings.registry)
        ScopedSection(
            title: "Billing", registry: settings.registry, keys: ["anthropic_cycle_day"],
            footer: "The day of the month Anthropic's billing cycle starts, which the spend lines count from."
        ) {
            RegistryRows(store: settings.registry, keys: ["anthropic_cycle_day"])
        }
    }
}

/// The Mistral plan Vibe sessions draw on, with its quota: whether the VM is signed in, the plan,
/// the week and month with their reset times, whether pay-as-you-go is on, and the sign-in block. Drawn only where
/// the server reports an account at all (the owner, with Vibe installed).
struct VibeAccountCard: View {
    let store: VibeAccountStore
    let connections: ConnectionsStore
    @Environment(UsageStore.self) private var usage

    var body: some View {
        if let account = store.account {
            ScopedSection(title: "Mistral") {
                if account.signedIn {
                    signedIn(account)
                } else if !VibeSignInPredicates.isChecking(account) {
                    Text(VibeAccountPresenter.signedOutText(account))
                        .font(PaiTypography.caption.font)
                        .foregroundStyle(PaiPalette.Semantic.warningText)
                        .accessibilityIdentifier("vibe-signed-out")
                }
                VibeSignInBlock(
                    store: store, accent: PaiPalette.primary500, textColor: PaiPalette.Semantic.textMuted)
                apiKeyRow
            }
            .task { await usage.refresh() }
        }
    }

    @ViewBuilder
    private var apiKeyRow: some View {
        if let text = VibeAccountPresenter.apiKeyText(connections.connections) {
            LabeledContent("Mistral API key") {
                Text(text).foregroundStyle(PaiPalette.Semantic.textMuted)
            }
            .accessibilityIdentifier("vibe-api-key")
            Text(VibeAccountPresenter.apiKeyNote)
                .font(PaiTypography.caption.font)
                .foregroundStyle(PaiPalette.Semantic.textMuted)
        }
    }

    @ViewBuilder
    private func signedIn(_ account: VibeAccount) -> some View {
        LabeledContent("Sign-in") {
            Text(VibeAccountPresenter.signInText(account))
                .foregroundStyle(PaiPalette.green500)
        }
        .accessibilityIdentifier("vibe-sign-in")
        Text(VibeAccountPresenter.planReadNote(account))
            .font(PaiTypography.caption.font)
            .foregroundStyle(PaiPalette.Semantic.textMuted)
        if let since = VibeAccountPresenter.signedInSinceText(account) {
            LabeledContent("Signed in since") {
                Text(since).foregroundStyle(PaiPalette.Semantic.textMuted)
            }
            .accessibilityIdentifier("vibe-signed-in-since")
            Text(VibeAccountPresenter.signedInSinceNote)
                .font(PaiTypography.caption.font)
                .foregroundStyle(PaiPalette.Semantic.textMuted)
        }
        // The server's one reading of the plan where it has one, the agent's own report otherwise.
        let week: MistralUsageWindow? = usage.usage?.mistral?.week
        let month: MistralUsageWindow? = usage.usage?.mistral?.month
        usageRow(
            "This week", id: "vibe-week", pct: week?.utilization ?? account.weekPct,
            resetsAt: week?.resetsAt ?? account.weekResetsAt)
        usageRow(
            "This month", id: "vibe-month", pct: month?.utilization ?? account.monthPct,
            resetsAt: month?.resetsAt ?? account.monthResetsAt)
        LabeledContent("Pay-as-you-go") {
            Text(VibeAccountPresenter.paygText(account.payg))
                .foregroundStyle(
                    account.payg == true ? PaiPalette.Semantic.warningText : PaiPalette.Semantic.textMuted)
        }
        .accessibilityIdentifier("vibe-payg")
        if account.payg == true {
            Text(VibeAccountPresenter.paygOnWarning)
                .font(PaiTypography.caption.font)
                .foregroundStyle(PaiPalette.Semantic.warningText)
        } else if account.payg == false {
            Text(VibeAccountPresenter.paygOffNote)
                .font(PaiTypography.caption.font)
                .foregroundStyle(PaiPalette.Semantic.textMuted)
        }
    }

    private func usageRow(_ title: String, id: String, pct: Double?, resetsAt: String?) -> some View {
        LabeledContent(title) {
            Text(VibeAccountPresenter.usageText(pct: pct, resetsAt: resetsAt))
                .foregroundStyle(
                    VibeAccountPresenter.isNearlySpent(pct)
                        ? PaiPalette.Semantic.warningText : PaiPalette.Semantic.textMuted
                )
                .multilineTextAlignment(.trailing)
        }
        .accessibilityIdentifier(id)
    }
}

/// Services PAI reaches on its own, with a key the server holds so an agent can use them
/// unattended.
struct IntegrationsSections: View {
    let settings: SettingsStore

    var body: some View {
        ConnectionCards(settings: settings, kinds: [.integration])
    }
}

/// The connections of some kinds as cards, read when the page opens.
struct ConnectionCards: View {
    let settings: SettingsStore
    let kinds: [ConnectionKind]

    private var store: ConnectionsStore { settings.connections }

    var body: some View {
        if store.connections == nil {
            Section {
                if let error = store.loadError {
                    Text(error)
                        .font(PaiTypography.caption.font)
                        .foregroundStyle(PaiPalette.Semantic.errorText)
                } else {
                    ProgressView()
                }
            }
        }
        ForEach(store.connections(ofKinds: kinds)) { connection in
            ConnectionCard(connection: connection, settings: settings)
        }
    }
}

private struct ConnectionCard: View {
    let connection: ServiceConnection
    let settings: SettingsStore

    @State private var address = ""

    private var store: ConnectionsStore { settings.connections }

    var body: some View {
        ScopedSection(title: connection.label, footer: connection.note) {
            LabeledContent("Status") {
                Text(statusText)
                    .foregroundStyle(statusColor)
                    .multilineTextAlignment(.trailing)
            }
            .accessibilityIdentifier("connection-status-\(connection.id)")
            if let url = connection.baseUrl {
                LabeledContent("Address") {
                    Text(url)
                        .font(.system(.footnote, design: .monospaced))
                        .foregroundStyle(PaiPalette.Semantic.textMuted)
                        .multilineTextAlignment(.trailing)
                }
            }
            if let part = connection.baseUrlParam { addressPart(part) }
            if let credential = connection.credential {
                keyRow(
                    title: keyTitle(credential), secret: credential.secret, set: credential.set,
                    updatedAt: credential.updatedAt)
            }
            ForEach(connection.extra, id: \.secret) { extra in
                keyRow(title: extra.label, secret: extra.secret, set: extra.set, updatedAt: extra.updatedAt)
            }
            if connection.testable { testRow }
            if !connection.usedBy.isEmpty {
                LabeledContent("Used by") {
                    Text(connection.usedBy.map(\.label).joined(separator: ", "))
                        .font(PaiTypography.caption.font)
                        .foregroundStyle(PaiPalette.Semantic.textMuted)
                        .multilineTextAlignment(.trailing)
                }
            }
            if let spend = spendText {
                LabeledContent("This cycle", value: spend)
            }
        }
        .onAppear { address = connection.baseUrlParam?.value ?? "" }
    }

    private func keyTitle(_ credential: ConnectionCredential) -> String { "API key" }

    /// The key field of a secret, its state taken from the list so a key set elsewhere shows here,
    /// and the list read again when a save or a clear here changes it.
    private func keyRow(title: String, secret: String, set: Bool, updatedAt: String?) -> some View {
        let field = settings.keyField(forSecret: secret)
        let known = SecretStatus(set: set, updatedAt: updatedAt)
        return SecretField(title: title, identifier: "key-\(secret)", field: field)
            .onAppear { if field.status != known { field.applyStatus(known) } }
            .onChange(of: known) { _, next in if field.status != next { field.applyStatus(next) } }
            .onChange(of: field.status?.set) { _, now in
                if now != set { Task { await store.load() } }
            }
    }

    private func addressPart(_ part: ConnectionAddressPart) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            LabeledContent("Product id") {
                TextField("From the deployment", text: $address)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .multilineTextAlignment(.trailing)
            }
            if address != (part.value ?? "") {
                Button("Save") { Task { await store.setAddressPart(address, of: connection) } }
                    .buttonStyle(.borderless)
            }
            if let error = store.addressError {
                Text(error)
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.Semantic.errorText)
            }
        }
    }

    @ViewBuilder
    private var testRow: some View {
        HStack {
            Button(store.testing.contains(connection.id) ? "Testing…" : "Test") {
                Task { await store.test(connection) }
            }
            .disabled(store.testing.contains(connection.id))
            .accessibilityIdentifier("connection-test-\(connection.id)")
            Spacer()
            if let result = store.tests[connection.id] {
                Text(result.ok ? "Works · \(result.latencyMs) ms" : (result.message ?? "Failed"))
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(result.ok ? PaiPalette.Semantic.textMuted : PaiPalette.Semantic.errorText)
                    .multilineTextAlignment(.trailing)
            }
        }
        if let error = store.testError[connection.id] {
            Text(error)
                .font(PaiTypography.caption.font)
                .foregroundStyle(PaiPalette.Semantic.errorText)
        }
    }

    private var statusText: String {
        let base: String
        switch connection.status {
        case .ok: base = "Working"
        case .noKey: base = "No key"
        case .tripped: base = "Paused"
        case .failing: base = "Failing"
        case .unrecognized(let raw): base = raw
        }
        guard let detail = connection.statusDetail, !detail.isEmpty else { return base }
        return "\(base): \(detail)"
    }

    private var statusColor: Color {
        switch connection.status {
        case .ok: PaiPalette.Semantic.textMuted
        case .noKey: PaiPalette.Semantic.warningText
        case .tripped, .failing: PaiPalette.Semantic.errorText
        case .unrecognized: PaiPalette.Semantic.textMuted
        }
    }

    private var spendText: String? {
        guard let spend = connection.spend, let calls = spend.calls, calls > 0 else { return nil }
        let cost = spend.costUsd.map { "$" + $0.formatted(.number.precision(.fractionLength(2))) }
        return [cost, "\(calls) calls"].compactMap { $0 }.joined(separator: " · ")
    }
}

/// Which model answers each part of PAI: one row per feature with its default and fallback, and the
/// line under it saying what a call would do now.
struct ModelsSections: View {
    let settings: SettingsStore
    @State private var editing: ModelFeature?

    private var store: ModelRoutesStore { settings.modelRoutes }

    var body: some View {
        if store.features == nil {
            Section {
                if let error = store.loadError {
                    Text(error)
                        .font(PaiTypography.caption.font)
                        .foregroundStyle(PaiPalette.Semantic.errorText)
                } else {
                    ProgressView()
                }
            }
        }
        ClaudeSessionModelsSections(settings: settings)
        group("Memory", "memory")
        group("Sessions and voice", "sessions")
        RegistryPlaceholder(store: settings.registry)
        if settings.registry.field("message_review_enabled") != nil {
            ScopedSection(title: "Message review", registry: settings.registry, keys: ["message_review_enabled"]) {
                RegistryRows(store: settings.registry, keys: ["message_review_enabled"])
            }
        }
        ScopedSection(
            title: "Memory, advanced", registry: settings.registry,
            keys: ["turn_summary_history_count", "turn_summary_history_tokens"],
            footer: "How much earlier turns a summary is given to read."
        ) {
            RegistryRows(
                store: settings.registry, keys: ["turn_summary_history_count", "turn_summary_history_tokens"])
        }
    }

    @ViewBuilder
    private func group(_ title: String, _ id: String) -> some View {
        let features = store.features(inGroup: id)
        if !features.isEmpty {
            ScopedSection(title: title) {
                ForEach(features) { feature in
                    row(feature)
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ feature: ModelFeature) -> some View {
        let content = VStack(alignment: .leading, spacing: 2) {
            Text(feature.label)
                .foregroundStyle(PaiPalette.Semantic.textPrimary)
            Text(feature.nowText)
                .font(PaiTypography.caption.font)
                .foregroundStyle(PaiPalette.Semantic.textMuted)
        }
        if feature.editable {
            Button {
                editing = feature
            } label: {
                HStack {
                    content
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(PaiPalette.Semantic.textFaint)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("model-row-\(feature.id)")
            // On the row's own button, with its own binding: a sheet hung on a container is
            // presented once per row it holds.
            .sheet(
                item: Binding(
                    get: { editing?.id == feature.id ? editing : nil },
                    set: { if $0 == nil { editing = nil } })
            ) { feature in
                ModelRouteSheet(
                    feature: feature, store: store, catalogue: settings.modelCatalog.catalog.ultrafast)
            }
        } else {
            content.accessibilityIdentifier("model-row-\(feature.id)")
        }
    }
}

/// One feature's default and fallback: a provider, a model and an effort for each, with only what
/// the server lists for that slot on offer. A refusal (a provider with no key) is shown as the
/// server words it.
private struct ModelRouteSheet: View {
    let feature: ModelFeature
    let store: ModelRoutesStore
    /// Names and payer tags for the options; absent until the catalogue has loaded.
    let catalogue: UltraFastCatalog?

    @Environment(\.dismiss) private var dismiss
    @State private var draft: ModelRouteDraft

    init(feature: ModelFeature, store: ModelRoutesStore, catalogue: UltraFastCatalog?) {
        self.feature = feature
        self.store = store
        self.catalogue = catalogue
        _draft = State(initialValue: ModelRouteDraft(feature: feature))
    }

    var body: some View {
        NavigationStack {
            Form {
                stepSection(title: "Default", forFallback: false)
                if draft.offersFallback {
                    Section {
                        Toggle(
                            "Fallback",
                            isOn: Binding(get: { draft.fallbackStep != nil }, set: { draft.setFallback(enabled: $0) })
                        )
                        .accessibilityIdentifier("model-fallback-toggle")
                    } footer: {
                        Text("Answers when the default cannot.")
                    }
                    if draft.fallbackStep != nil { stepSection(title: "Fallback", forFallback: true) }
                }
                if let error = store.saveError {
                    Section {
                        Text(error)
                            .font(PaiTypography.caption.font)
                            .foregroundStyle(PaiPalette.Semantic.errorText)
                            .accessibilityIdentifier("model-save-error")
                    }
                }
            }
            .paiListBackground()
            .navigationTitle(feature.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            if await store.save(feature, draft.update) { dismiss() }
                        }
                    }
                    .disabled(store.isSaving)
                    .accessibilityIdentifier("model-save")
                }
            }
            .onAppear { store.clearSaveError() }
        }
        .sheetHeights([.large])
    }

    private func optionLabel(provider: String, model: String) -> String {
        catalogue?.optionLabel(provider: provider, model: model) ?? model
    }

    @ViewBuilder
    private func stepSection(title: String, forFallback: Bool) -> some View {
        let step = forFallback ? draft.fallbackStep : draft.defaultStep
        if let step {
            Section(title) {
                Picker(
                    "Provider",
                    selection: Binding(
                        get: { step.provider }, set: { draft.chooseProvider($0, forFallback: forFallback) })
                ) {
                    ForEach(draft.providers(forFallback: forFallback), id: \.self) {
                        Text(ModelFeature.providerName($0)).tag($0)
                    }
                }
                Picker(
                    "Model",
                    selection: Binding(
                        get: { step.model }, set: { draft.chooseModel($0, forFallback: forFallback) })
                ) {
                    ForEach(draft.models(provider: step.provider, forFallback: forFallback), id: \.self) {
                        (model: String) in
                        Text(optionLabel(provider: step.provider, model: model)).tag(model)
                    }
                }
                let efforts = draft.efforts(provider: step.provider, model: step.model, forFallback: forFallback)
                if efforts.compactMap({ $0 }).count > 0 {
                    Picker(
                        "Effort",
                        selection: Binding(
                            get: { step.effort }, set: { draft.chooseEffort($0, forFallback: forFallback) })
                    ) {
                        ForEach(efforts, id: \.self) {
                            Text($0.map { CreateSessionStore.effortLevelLabels[$0] ?? $0 } ?? "None").tag($0)
                        }
                    }
                }
            }
        }
    }
}

/// What each Claude Code session name means: the default name, then per name its version, since
/// when and who moved it, one line per machine, and the one button that goes back a version (or
/// takes the skipped one again). The same page the web has; moving a name to a new version is the
/// weekly upkeep's job, not this screen's.
struct ClaudeSessionModelsSections: View {
    let settings: SettingsStore

    private var store: SessionModelDefinitionsStore { settings.sessionModels }

    var body: some View {
        if settings.registry.field("session_default_model") != nil {
            ScopedSection(
                title: "Claude Code sessions", registry: settings.registry, keys: ["session_default_model"],
                footer: "The name a new session starts on when none is picked."
            ) {
                RegistryRows(store: settings.registry, keys: ["session_default_model"])
            }
        }
        if let definitions = store.definitions {
            ForEach(definitions) { definition in
                ClaudeModelDefinitionCard(definition: definition, store: store)
            }
            if let error = store.actionError {
                Section {
                    Text(error)
                        .font(PaiTypography.caption.font)
                        .foregroundStyle(PaiPalette.Semantic.errorText)
                        .accessibilityIdentifier("session-models-error")
                }
            }
        } else if let error = store.loadError {
            Section {
                Text(error)
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.Semantic.errorText)
            }
        }
    }
}

private struct ClaudeModelDefinitionCard: View {
    let definition: SessionModelDefinition
    let store: SessionModelDefinitionsStore

    private var movedText: String? {
        guard let movedAt = definition.movedAt, let date = IsoTimestamp.date(from: movedAt) else { return nil }
        let day = date.formatted(.dateTime.day().month(.abbreviated))
        return definition.movedBy.map { "since \(day) by \($0)" } ?? "since \(day)"
    }

    private var skippedText: String? {
        guard let name = definition.skippedLabel else { return nil }
        guard let at = definition.skippedAt, let date = IsoTimestamp.date(from: at) else {
            return "Skipping \(name)"
        }
        let day: String = date.formatted(.dateTime.day().month(.abbreviated))
        return "Skipping \(name) since \(day)"
    }

    var body: some View {
        ScopedSection(title: definition.family.capitalized, scope: .everyone) {
            LabeledContent(definition.label, value: movedText ?? "")
                .accessibilityIdentifier("session-model-\(definition.family)")
            if let skippedText {
                Text(skippedText)
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.Semantic.textMuted)
            }
            ForEach(definition.machines) { machine in
                Text(definition.machineLine(machine))
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.Semantic.textMuted)
            }
            if let title = definition.useAgainTitle {
                Button(title) { Task { await store.useSkippedAgain(definition.family) } }
                    .disabled(store.busy.contains(definition.family))
                    .accessibilityIdentifier("session-model-follow-\(definition.family)")
            } else if let title = definition.backTitle {
                Button(title) { Task { await store.goBack(definition.family) } }
                    .disabled(store.busy.contains(definition.family))
                    .accessibilityIdentifier("session-model-back-\(definition.family)")
            }
        }
    }
}
