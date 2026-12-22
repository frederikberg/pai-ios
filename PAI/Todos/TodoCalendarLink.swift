import PAIKit
import SwiftUI

/// A new password for an account, typed into one field. It is held here only until the server took
/// it: emptied when the server refuses it (the one case where it was wrong), kept for any other
/// failure so a retry costs nothing. The store never sees it as state.
struct TodoCalendarPasswordForm: View {
    let store: TodoCalendarStore
    let account: TodoCalendarAccount
    /// Puts the caret in the field when the form appears.
    var focusOnAppear = false
    var onSaved: () -> Void = {}

    @State private var password = ""
    @FocusState private var focused: Bool

    var body: some View {
        SecureField("New app password for \(account.username)", text: $password)
            .textContentType(.password)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.go)
            .focused($focused)
            .onSubmit { send() }
            .task { if focusOnAppear { focused = true } }
        if let problem = store.problems[account.id] {
            Text(problem).font(.footnote).foregroundStyle(PaiPalette.Semantic.errorText)
        }
        Button(store.working.contains(account.id) ? "Checking…" : "Update password") { send() }
            .disabled(password.isEmpty || store.working.contains(account.id))
    }

    private func send() {
        guard !password.isEmpty, !store.working.contains(account.id) else { return }
        let typed = password
        Task {
            switch await store.setPassword(accountId: account.id, password: typed) {
            case .saved:
                password = ""
                onSaved()
            case .refused:
                password = ""
                focused = true
            case .failed:
                break
            }
        }
    }
}

/// An account the calendar server no longer takes: the person types the new password here.
struct TodoCalendarAccountProblem: View {
    let store: TodoCalendarStore
    let account: TodoCalendarAccount

    var body: some View {
        Section {
            Text(headline).font(.headline).foregroundStyle(PaiPalette.Semantic.errorText)
            Text(detail).font(.footnote).foregroundStyle(PaiPalette.Semantic.textMuted)
            if account.state == .signInRefused {
                TodoCalendarPasswordForm(store: store, account: account)
            }
        }
    }

    private var name: String { TodoCalendarWords.accountName(account) }

    private var headline: String {
        switch account.state {
        case .signInRefused: "The server refused the sign-in for \(name)"
        case .unreachable: "\(name) did not answer"
        default: "\(name) is no longer allowed"
        }
    }

    private var detail: String {
        switch account.state {
        case .signInRefused:
            "Syncing has stopped. Nothing was lost; your todos and the calendar are as they were. Enter the password again to continue."
        case .unreachable:
            "The sync tries again by itself, a little later each time. \(account.lastError ?? "")"
        default:
            "\(account.lastError ?? "The server refused the connection.") Disconnect and connect again with another address."
        }
    }
}

/// An account no calendar uses: it can carry on connecting at step 2, or be forgotten.
struct TodoCalendarUnusedAccountRow: View {
    let store: TodoCalendarStore
    let account: TodoCalendarAccount
    let onChoose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(TodoCalendarWords.accountName(account))
            HStack(spacing: 16) {
                Button("Choose a calendar", action: onChoose)
                Button("Remove", role: .destructive) { Task { await store.forgetAccount(account) } }
            }
            .buttonStyle(.borderless)
            .disabled(store.working.contains(account.id))
            if let problem = store.problems[account.id] {
                Text(problem).font(.footnote).foregroundStyle(PaiPalette.Semantic.errorText)
            }
        }
    }
}

/// One link: where it stands, its counts and controls, what is held or left alone, what the
/// calendar changed, and the account it signs in with. Several `Section`s, so it is placed straight
/// in a `Form`; the dialogs these actions open hang on the form itself (`onDisconnect`).
struct TodoCalendarLinkSections: View {
    /// Lines of activity shown before "Show all": the newest few, so the controls stay in reach.
    private static let foldedLines = 5

    let store: TodoCalendarStore
    let link: TodoCalendarLink
    let account: TodoCalendarAccount?
    let listName: String
    let onDisconnect: () -> Void

    @State private var showAllActivity = false
    @State private var updatingPassword = false

    private var busy: Bool { store.working.contains(link.id) }

    var body: some View {
        headerSection
        if link.state == .held {
            TodoCalendarHeldSection(store: store, link: link, account: account, onDisconnect: onDisconnect)
        }
        if link.state == .preview { startSection }
        if link.state != .closing { countsSection }
        actionsSection
        if !link.heldPairs.isEmpty { heldSection }
        if !link.leftAlone.isEmpty { leftAloneSection }
        if link.state != .closing { activitySection }
        if let account { accountSection(account) }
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
            if link.state == .broken, let reason = link.broken, let next = TodoCalendarWords.brokenNext(reason) {
                Text(
                    "\(next) The sync checks by itself and continues once the cause is gone. Your todos and the calendar are untouched."
                )
                .font(.footnote).foregroundStyle(PaiPalette.Semantic.textMuted)
            }
            if let message = problemLine {
                Text(message).font(.footnote).foregroundStyle(PaiPalette.Semantic.errorText)
            }
            if let notice = store.notice {
                Text(notice).font(.footnote).foregroundStyle(PaiPalette.Semantic.textMuted)
            }
        }
    }

    private var subtitle: String {
        var parts = ["List \(listName)"]
        if let tag = link.tag { parts.append("tag \(tag)") }
        if let account { parts.append("account \(TodoCalendarWords.accountName(account))") }
        return parts.joined(separator: " · ")
    }

    private var statusLine: String {
        switch link.state {
        case .active: TodoCalendarWords.checked(link)
        case .paused: "Paused. Nothing is synced either way until you resume; nothing is lost meanwhile."
        case .held: "Stopped. \(holdWords)"
        case .broken: "Cannot sync. \(brokenWords)"
        case .closing:
            "Removing the events this connection created: \(link.closingLeft ?? 0) left. It runs in the background, 50 at a time. Your todos are untouched."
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
        if let refusal = store.problems[link.id] { return refusal }
        guard let error = link.lastError, link.state != .closing else { return nil }
        return "The latest check failed: \(error)"
    }

    private var startSection: some View {
        Section {
            Button("Read the preview and start") { Task { await store.resumeConnect(link) } }
        } footer: {
            Text("Nothing has been written to the calendar or to your todos yet.")
        }
    }

    // MARK: Counts, controls, held, left alone

    private var countsSection: some View {
        Section {
            LabeledContent("Synced", value: "\(link.counts.synced)")
            if link.counts.held > 0 { LabeledContent("Held back", value: "\(link.counts.held)") }
            if link.counts.leftAlone > 0 { LabeledContent("Events left alone", value: "\(link.counts.leftAlone)") }
            if link.counts.frozen > 0 { LabeledContent("Done todos kept", value: "\(link.counts.frozen)") }
        }
    }

    private var actionsSection: some View {
        Section {
            if link.state == .active || link.state == .paused {
                Button(busy ? "Syncing…" : "Sync now") { Task { await store.syncNow(link) } }
                    .disabled(busy || link.state == .paused)
                Button(link.state == .paused ? "Resume" : "Pause") {
                    Task { await store.setPaused(link, paused: link.state == .active) }
                }
                .disabled(busy)
            }
            if link.state != .held {
                Button("Disconnect…", role: .destructive, action: onDisconnect)
                    .disabled(busy || link.state == .closing)
            }
        }
    }

    private var heldSection: some View {
        Section {
            ForEach(link.heldPairs) { pair in
                VStack(alignment: .leading, spacing: 2) {
                    Text(pair.title.isEmpty ? "Untitled" : pair.title)
                    Text(TodoCalendarWords.held(pair.reason)).font(.footnote)
                        .foregroundStyle(PaiPalette.Semantic.textMuted)
                    Text(pair.lift).font(.footnote).foregroundStyle(PaiPalette.Semantic.textMuted)
                }
            }
        } header: {
            Text("Held todos")
        } footer: {
            Text("These are not synced until what holds them is gone.")
        }
    }

    /// "Make a todo" is offered while the link runs.
    private var makeTodoAction: ((String) -> Void)? {
        guard link.state == .active else { return nil }
        return { (uid: String) in
            Task { await store.makeTodo(link, uid: uid) }
        }
    }

    private var leftAloneSection: some View {
        Section {
            TodoCalendarLeftAloneGroups(
                groups: link.leftAlone,
                onMake: makeTodoAction,
                busy: busy)
        } header: {
            Text("Events left alone")
        } footer: {
            Text("The sync never changes these events.")
        }
    }

    // MARK: Activity

    @ViewBuilder private var activitySection: some View {
        if let lines = store.activity[link.id] {
            Section {
                if lines.isEmpty {
                    Text(
                        "The calendar has not changed any of your todos yet. Changes it makes to them are listed here."
                    )
                    .font(.footnote).foregroundStyle(PaiPalette.Semantic.textMuted)
                }
                ForEach(shownLines(lines)) { line in
                    activityRow(line)
                }
                if lines.count > Self.foldedLines {
                    Button(showAllActivity ? "Show fewer" : "Show all \(lines.count)") { showAllActivity.toggle() }
                }
            } header: {
                Text("Latest activity")
            } footer: {
                if !lines.isEmpty {
                    Text(
                        "Undo takes back one todo's change. Undo since takes back everything from that line on; you see the counts first."
                    )
                }
            }
        }
    }

    private func shownLines(_ lines: [TodoCalendarActivityLine]) -> [TodoCalendarActivityLine] {
        showAllActivity ? lines : Array(lines.prefix(Self.foldedLines))
    }

    private func activityRow(_ line: TodoCalendarActivityLine) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(line.text)
                Text(TodoCalendarWords.ago(line.at)).font(.footnote).foregroundStyle(PaiPalette.Semantic.textMuted)
            }
            Spacer(minLength: 8)
            if line.undone {
                Text("Undone").font(.footnote).foregroundStyle(PaiPalette.Semantic.textMuted)
            } else if line.changeId != nil {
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

    // MARK: Account

    private func accountSection(_ account: TodoCalendarAccount) -> some View {
        Section {
            Text("Account \(TodoCalendarWords.accountName(account))")
                .font(.footnote).foregroundStyle(PaiPalette.Semantic.textMuted)
            if updatingPassword {
                TodoCalendarPasswordForm(
                    store: store, account: account, focusOnAppear: true, onSaved: { updatingPassword = false })
                Button("Cancel") { updatingPassword = false }
            } else if account.state == .ok {
                Button("Update password") { updatingPassword = true }
            }
        }
    }
}

/// A link a guard or another cause stopped: the pass it stopped on, and the ways out. The safe
/// choice, keeping the todos, comes first.
struct TodoCalendarHeldSection: View {
    let store: TodoCalendarStore
    let link: TodoCalendarLink
    let account: TodoCalendarAccount?
    let onDisconnect: () -> Void

    private var busy: Bool { store.working.contains(link.id) }

    private var reason: String { link.hold?.reason ?? "" }

    var body: some View {
        Section {
            if let hold = link.hold {
                Text("Stopped: \(hold.message)").foregroundStyle(PaiPalette.Semantic.warningText)
                if let next = TodoCalendarWords.holdNext(hold.reason) {
                    Text(next).font(.footnote).foregroundStyle(PaiPalette.Semantic.textMuted)
                }
            }
            if let preview = store.heldPreview(of: link) {
                TodoCalendarPreviewRows(preview: preview, held: true)
            }
            if reason == "principal_changed", let account {
                TodoCalendarPasswordForm(store: store, account: account)
            }
            if TodoCalendarWords.canResolve(holdReason: reason) {
                Button("Keep my todos and put the calendar back") {
                    Task { await store.resolve(link, action: .keepTodos) }
                }
                .fontWeight(.semibold)
                .disabled(busy)
                Button(TodoCalendarWords.applyLabel(store.heldPreview(of: link))) {
                    Task { await store.resolve(link, action: .apply) }
                }
                .disabled(busy)
            }
            Button("Disconnect…", role: .destructive, action: onDisconnect)
                .disabled(busy)
        } header: {
            Text("Stopped")
        } footer: {
            if TodoCalendarWords.canResolve(holdReason: reason) {
                Text(
                    "Putting the calendar back keeps every todo as it is. Events people made in the calendar stay and are left alone."
                )
            }
        }
    }
}

/// Events the sync leaves alone, one group per reason with its first events and their days. With
/// `onMake`, an event that can become a todo offers "Make a todo"; the other groups are never read
/// or changed, so there is nothing to make. The count is the group's own, so "and N more" never
/// hides a number.
struct TodoCalendarLeftAloneGroups: View {
    let groups: [TodoCalendarLeftAloneGroup]
    var onMake: ((String) -> Void)?
    var busy = false

    var body: some View {
        ForEach(groups) { group in
            DisclosureGroup("\(group.count) · \(TodoCalendarWords.leftAlone(group.reason))") {
                if let why = TodoCalendarWords.leftAloneWhy(group.reason) {
                    Text(why).font(.footnote).foregroundStyle(PaiPalette.Semantic.textMuted)
                }
                ForEach(group.items) { item in
                    row(item)
                }
                if group.count > group.items.count {
                    Text("and \(group.count - group.items.count) more")
                        .font(.footnote).foregroundStyle(PaiPalette.Semantic.textMuted)
                }
            }
        }
    }

    private func row(_ item: TodoCalendarLeftAloneItem) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title.isEmpty ? "Untitled event" : item.title)
                if let day = item.day {
                    Text(TodoCalendarWords.dayWords(day)).font(.footnote).foregroundStyle(PaiPalette.Semantic.textMuted)
                }
            }
            Spacer(minLength: 8)
            if let onMake, item.importable {
                Button("Make a todo") { onMake(item.uid) }
                    .buttonStyle(.borderless)
                    .disabled(busy)
            }
        }
    }
}

/// The counts and effects of a preview: what a pass would do, nothing written. In a stopped link's
/// banner (`held`) the lines that only belong to starting are left out.
struct TodoCalendarPreviewRows: View {
    let preview: TodoCalendarPreview
    var held = false

    var body: some View {
        ForEach(TodoCalendarWords.previewLines(preview, held: held), id: \.self) { line in
            Text(line)
        }
        if !preview.effects.isEmpty {
            DisclosureGroup("Todos that will change (\(preview.effectsTotal))") {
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
        if let guardText = preview.guardText, !held {
            VStack(alignment: .leading, spacing: 2) {
                Text("This is an unusually large change").font(.footnote.weight(.semibold))
                Text(TodoCalendarWords.guardLine(guardText)).font(.footnote)
            }
            .foregroundStyle(PaiPalette.Semantic.warningText)
        }
    }
}
