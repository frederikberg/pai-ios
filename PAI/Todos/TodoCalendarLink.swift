import PAIKit
import SwiftUI

/// An account the calendar server no longer takes: the person types the new password here.
struct TodoCalendarAccountProblem: View {
    let store: TodoCalendarStore
    let account: TodoCalendarAccount

    // Held by the view only until the server took it; the store never sees it.
    @State private var password = ""

    var body: some View {
        Section {
            Text(headline).font(.headline).foregroundStyle(PaiPalette.Semantic.errorText)
            Text(detail).font(.footnote).foregroundStyle(PaiPalette.Semantic.textMuted)
            if account.state == .signInRefused { passwordFields }
            if let problem = store.problems[account.id] {
                Text(problem).foregroundStyle(PaiPalette.Semantic.errorText)
            }
        } header: {
            Text(account.label)
        }
    }

    private var headline: String {
        switch account.state {
        case .signInRefused: "Sign-in refused"
        case .unreachable: "The server does not answer"
        default: "The server refused the connection"
        }
    }

    private var detail: String {
        switch account.state {
        case .signInRefused:
            "Syncing stopped until you enter a new password for \(account.username). Make an app password in your calendar provider's security settings."
        default:
            account.lastError ?? "Syncing tries again by itself."
        }
    }

    @ViewBuilder private var passwordFields: some View {
        SecureField("New password", text: $password)
            .textContentType(.password)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        Button("Update password") {
            Task {
                if await store.setPassword(accountId: account.id, password: password) { password = "" }
            }
        }
        .disabled(password.isEmpty || store.working.contains(account.id))
    }
}

/// One link: where it stands, its counts, what is held or left alone, what the calendar changed,
/// and the actions on it. Several `Section`s, so it is placed straight in a `Form`; the dialogs
/// these actions open hang on the form itself (`onDisconnect`).
struct TodoCalendarLinkSections: View {
    let store: TodoCalendarStore
    let link: TodoCalendarLink
    let accountLabel: String
    let onDisconnect: () -> Void

    private var busy: Bool { store.working.contains(link.id) }

    var body: some View {
        headerSection
        if link.state == .held { TodoCalendarHeldSection(store: store, link: link) }
        if link.state == .preview { startSection }
        countsSection
        if !link.heldPairs.isEmpty { heldSection }
        if !link.leftAlone.isEmpty { leftAloneSection }
        activitySection
        actionsSection
    }

    // MARK: Where it stands

    private var headerSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text(link.calendarName).font(.headline)
                Text(subtitle).font(.footnote).foregroundStyle(PaiPalette.Semantic.textMuted)
                Text(statusLine).font(.subheadline).foregroundStyle(statusColor)
            }
            .task(id: link.lastPassAt) { await store.loadActivity(link) }
            if let message = problemLine {
                Text(message).font(.footnote).foregroundStyle(PaiPalette.Semantic.errorText)
            }
            if let notice = store.notice {
                Text(notice).font(.footnote).foregroundStyle(PaiPalette.Semantic.textMuted)
            }
        }
    }

    private var subtitle: String {
        let tag = link.tag.map { " · #\($0)" } ?? ""
        return accountLabel.isEmpty ? tag : accountLabel + tag
    }

    private var statusLine: String {
        switch link.state {
        case .active: "In step, checked \(TodoCalendarWords.ago(link.lastPassAt))"
        case .paused: "Paused. Nothing is synced until you resume."
        case .held: "Stopped. \(holdWords)"
        case .broken: "Not working. \(brokenWords)"
        case .closing: "Removing events: \(link.closingLeft ?? 0) left"
        case .preview: "Not started yet"
        case .unrecognized(let raw): raw
        }
    }

    private var holdWords: String {
        guard let hold = link.hold else { return "" }
        return TodoCalendarWords.hold(hold.reason)
    }

    private var brokenWords: String {
        guard let reason = link.broken else { return "" }
        return TodoCalendarWords.broken(reason)
    }

    private var statusColor: Color {
        switch link.state {
        case .active: PaiPalette.Semantic.textMuted
        case .held, .broken: PaiPalette.Semantic.errorText
        default: PaiPalette.Semantic.warningText
        }
    }

    /// A refusal of the last action, else what the last pass met.
    private var problemLine: String? {
        store.problems[link.id] ?? (link.state == .active ? link.lastError : nil)
    }

    private var startSection: some View {
        Section {
            Button("Read the preview and start") { Task { await store.resumeConnect(link) } }
        } footer: {
            Text("Nothing has been written to the calendar or to your todos yet.")
        }
    }

    // MARK: Counts, held, left alone

    private var countsSection: some View {
        Section {
            LabeledContent("Todos in step", value: "\(link.counts.synced)")
            if link.counts.held > 0 { LabeledContent("Held", value: "\(link.counts.held)") }
            if link.counts.leftAlone > 0 { LabeledContent("Events left alone", value: "\(link.counts.leftAlone)") }
            if link.counts.waiting > 0 { LabeledContent("Waiting for the calendar", value: "\(link.counts.waiting)") }
            if link.counts.frozen > 0 { LabeledContent("Done, no longer compared", value: "\(link.counts.frozen)") }
        }
    }

    private var heldSection: some View {
        Section {
            ForEach(link.heldPairs) { pair in
                VStack(alignment: .leading, spacing: 2) {
                    Text(pair.title)
                    Text(TodoCalendarWords.held(pair.reason)).font(.footnote)
                        .foregroundStyle(PaiPalette.Semantic.textMuted)
                    Text(pair.lift).font(.footnote).foregroundStyle(PaiPalette.Semantic.textMuted)
                }
            }
        } header: {
            Text("Held")
        } footer: {
            Text("These stay as they are on both sides until what holds them is gone.")
        }
    }

    private var leftAloneSection: some View {
        Section {
            ForEach(link.leftAlone) { group in
                DisclosureGroup("\(group.count) · \(TodoCalendarWords.leftAlone(group.reason))") {
                    ForEach(group.items) { item in
                        leftAloneRow(item)
                    }
                    if group.count > group.items.count {
                        Text("and \(group.count - group.items.count) more")
                            .font(.footnote).foregroundStyle(PaiPalette.Semantic.textMuted)
                    }
                }
            }
        } header: {
            Text("Left alone")
        } footer: {
            Text("The sync never changes these events. Make a todo of one to bring it in.")
        }
    }

    private func leftAloneRow(_ item: TodoCalendarLeftAloneItem) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                if let day = item.day { Text(day).font(.footnote).foregroundStyle(PaiPalette.Semantic.textMuted) }
            }
            Spacer(minLength: 8)
            Button("Make a todo") { Task { await store.resolvePair(link, uid: item.uid) } }
                .buttonStyle(.borderless)
                .disabled(busy)
        }
    }

    // MARK: Activity

    @ViewBuilder private var activitySection: some View {
        let lines = store.activity[link.id] ?? []
        if !lines.isEmpty {
            Section {
                ForEach(lines.prefix(10)) { line in
                    activityRow(line)
                }
            } header: {
                Text("Latest changes")
            } footer: {
                Text(
                    "Undo takes back one todo's change. Undo since takes back everything from that line on; you see the counts first."
                )
            }
        }
    }

    private func activityRow(_ line: TodoCalendarActivityLine) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(line.text)
                Text(TodoCalendarWords.ago(line.at)).font(.footnote).foregroundStyle(PaiPalette.Semantic.textMuted)
            }
            Spacer(minLength: 8)
            if line.changeId != nil {
                Menu("Undo") {
                    Button("Undo this change") { Task { await store.undoLine(link, line) } }
                    if line.seqBefore != nil {
                        Button("Undo everything since here…") { Task { await store.planUndo(link, since: line) } }
                    }
                }
                .disabled(busy)
            }
        }
    }

    // MARK: Actions

    private var actionsSection: some View {
        Section {
            if link.state == .active || link.state == .paused {
                Button("Sync now") { Task { await store.syncNow(link) } }
                    .disabled(busy || link.state == .paused)
                Button(link.state == .paused ? "Resume" : "Pause") {
                    Task { await store.setPaused(link, paused: link.state == .active) }
                }
                .disabled(busy)
            }
            Button("Disconnect…", role: .destructive, action: onDisconnect)
                .disabled(busy || link.state == .closing)
        }
    }
}

/// A link a guard stopped: the pass it stopped on, and the three ways out.
struct TodoCalendarHeldSection: View {
    let store: TodoCalendarStore
    let link: TodoCalendarLink

    private var busy: Bool { store.working.contains(link.id) }

    var body: some View {
        Section {
            if let hold = link.hold {
                Text(hold.message).foregroundStyle(PaiPalette.Semantic.warningText)
            }
            if let preview = store.heldPreview(of: link) {
                TodoCalendarPreviewRows(preview: preview)
            }
            Button("Apply it") { Task { await store.resolve(link, action: .apply) } }
                .disabled(busy)
            Button("Keep my todos and put the calendar back") {
                Task { await store.resolve(link, action: .keepTodos) }
            }
            .disabled(busy)
        } header: {
            Text("Stopped")
        } footer: {
            Text("Events people made in the calendar stay and are left alone. Both choices start the sync again.")
        }
    }
}

/// The counts and effects of a preview: what a pass would do, nothing written.
struct TodoCalendarPreviewRows: View {
    let preview: TodoCalendarPreview

    var body: some View {
        LabeledContent("Events to create", value: "\(preview.creates)")
        LabeledContent("Events to update", value: "\(preview.updates)")
        LabeledContent("Events to remove", value: "\(preview.removes)")
        if preview.paired > 0 { LabeledContent("Already paired with a todo", value: "\(preview.paired)") }
        if !preview.effects.isEmpty {
            DisclosureGroup("Changes to your todos (\(preview.effectsTotal))") {
                ForEach(preview.effects) { effect in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(effect.title)
                        Text("\(TodoCalendarWords.effect(effect.kind)): \(effect.text)")
                            .font(.footnote).foregroundStyle(PaiPalette.Semantic.textMuted)
                    }
                }
                if preview.effectsTotal > preview.effects.count {
                    Text("and \(preview.effectsTotal - preview.effects.count) more")
                        .font(.footnote).foregroundStyle(PaiPalette.Semantic.textMuted)
                }
            }
        }
        if let guardText = preview.guardText {
            Text(guardText).font(.footnote).foregroundStyle(PaiPalette.Semantic.warningText)
        }
    }
}
