import PAIKit
import SwiftUI

/// The four connect steps, one form each: the account, the calendar, what goes in, and the
/// preview that is read before anything is written.
struct TodoCalendarConnect: View {
    private enum Field: Hashable {
        case server, user, password
    }

    let store: TodoCalendarStore
    let lists: [TodoList]
    let tags: [TodoTag]

    // Server and user name live here, above the steps, so Back keeps them. The password is held
    // while the sign-in is tried: emptied when the server refuses it (the one case where it was
    // wrong), kept for every other refusal, and gone once the step changes. The store only ever
    // receives it as an argument.
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @FocusState private var focus: Field?

    var body: some View {
        Group {
            switch store.wizard?.step ?? .account {
            case .account: accountStep
            case .calendar: calendarStep
            case .scope: scopeStep
            case .preview: previewStep
            }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(store.wizard?.link == nil ? "Cancel" : "Discard") {
                    Task { await store.cancelConnect() }
                }
            }
        }
        .onChange(of: store.wizard?.step) { _, _ in password = "" }
        .onDisappear { password = "" }
    }

    private var wizard: TodoCalendarStore.Wizard? { store.wizard }

    @ViewBuilder private func problem(_ text: String?) -> some View {
        if let text {
            Section { Text(text).foregroundStyle(PaiPalette.Semantic.errorText) }
        }
    }

    // MARK: 1 Account

    private var usableAccounts: [TodoCalendarAccount] {
        (store.answer?.accounts ?? []).filter { $0.state == .ok }
    }

    private var accountStep: some View {
        Form {
            if !usableAccounts.isEmpty { knownAccountsSection }
            if store.accountsFull {
                fullSection
            } else {
                signInSection
                suggestedHosts
                problem(wizard?.problem)
                Section {
                    Button(wizard?.busy == true ? "Signing in…" : "Sign in") { signIn() }
                        .disabled(!canSignIn)
                }
            }
        }
        .task { if !store.accountsFull { focus = .server } }
        .onChange(of: wizard?.signInFailures) { _, _ in
            // Focus follows what is wrong: the password after a refused sign-in, the address after any other refusal.
            if wizard?.passwordRefused == true {
                password = ""
                focus = .password
            } else {
                focus = .server
            }
        }
    }

    private var knownAccountsSection: some View {
        Section {
            ForEach(usableAccounts) { account in
                Button(TodoCalendarWords.accountName(account)) { Task { await store.chooseAccount(account) } }
                    .disabled(wizard?.busy == true)
            }
        } header: {
            Text("An account you already connected")
        } footer: {
            if !store.accountsFull { Text("Or sign in to another account below.") }
        }
    }

    private var fullSection: some View {
        Section {
            let limit = store.answer?.limits.accounts ?? 0
            Text("You have \(limit) accounts connected, the most there can be.")
                .foregroundStyle(PaiPalette.Semantic.warningText)
            if store.unusedAccounts.isEmpty {
                Text("Every one of them has a calendar; disconnect a calendar first, then remove its account.")
                    .font(.footnote)
            } else {
                Text("Remove one that has no calendar to add another:").font(.footnote)
                ForEach(store.unusedAccounts) { account in
                    TodoCalendarUnusedAccountRow(
                        store: store, account: account, onChoose: { Task { await store.chooseAccount(account) } })
                }
            }
        }
    }

    private var signInFooter: String {
        [
            "A host name is enough, for example cloud.example.com. The server must be reachable from the internet over https; one that only your home network can see cannot be used.",
            "Works with any CalDAV calendar: Nextcloud (your server's address), iCloud (enter caldav.icloud.com and an app-specific password from appleid.apple.com) or Fastmail (enter caldav.fastmail.com and an app password).",
            "Use an app password, made in your calendar provider's security settings, so you can revoke it on its own. It is sent to this server and the hosts it points to, kept encrypted, and never shown again.",
        ].joined(separator: "\n\n")
    }

    private var signInSection: some View {
        Section {
            TextField("Server address", text: $address)
                .keyboardType(.URL)
                .textContentType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focus, equals: .server)
                .submitLabel(.next)
                .onSubmit { focus = .user }
            TextField("User name", text: $username)
                .textContentType(.username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focus, equals: .user)
                .submitLabel(.next)
                .onSubmit { focus = .password }
            SecureField("App password", text: $password)
                .textContentType(.password)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focus, equals: .password)
                .submitLabel(.go)
                .onSubmit { if canSignIn { signIn() } }
        } header: {
            Text("Step 1 of 4 · Your calendar account")
        } footer: {
            Text(signInFooter)
        }
    }

    @ViewBuilder private var suggestedHosts: some View {
        let hosts = store.answer?.suggestedHosts ?? []
        if !hosts.isEmpty {
            Section("Allowed servers") {
                ForEach(hosts, id: \.self) { host in
                    Button(host) { address = host }
                }
            }
        }
    }

    private var canSignIn: Bool {
        !address.isEmpty && !username.isEmpty && !password.isEmpty && wizard?.busy != true
    }

    private func signIn() {
        let pass = password
        Task { await store.signIn(address: address, username: username, password: pass) }
    }

    // MARK: 2 Calendar

    private var calendarStep: some View {
        Form {
            if wizard?.needsPassword == true {
                needsPasswordSection
            } else {
                calendarsSection
            }
            problem(wizard?.problem)
            Section {
                Button(wizard?.busy == true ? "Working…" : "Continue") { Task { await store.continueFromCalendar() } }
                    .disabled(wizard?.busy == true || wizard?.needsPassword == true || !canContinueCalendar)
                if wizard?.calendars.isEmpty == true, wizard?.problem != nil, let account = wizard?.account {
                    Button("Try again") { Task { await store.chooseAccount(account) } }
                }
                Button("Back") { store.backToAccount() }
            }
        }
    }

    private var calendarsSection: some View {
        Section {
            if wizard?.made == nil { newCalendarRow }
            ForEach(wizard?.calendars ?? []) { calendar in
                calendarRow(calendar)
            }
        } header: {
            Text("Step 2 of 4 · Which calendar")
        } footer: {
            Text(hostsLine)
        }
    }

    @ViewBuilder private var needsPasswordSection: some View {
        if let account = wizard?.account {
            Section {
                Text(
                    "Enter the password for \(TodoCalendarWords.accountName(account)) again to see its calendars. Nothing else is lost."
                )
                .font(.footnote)
                TodoCalendarPasswordForm(store: store, account: account, focusOnAppear: true)
            } header: {
                Text("The server refuses the saved password")
            } footer: {
                Text(hostsLine)
            }
        }
    }

    private var hostsLine: String {
        guard let account = wizard?.account else { return "" }
        let hosts = account.hosts.isEmpty ? "" : " Your password is sent to: \(account.hosts.joined(separator: ", "))."
        return "Signed in as \(account.username).\(hosts)"
    }

    private var canContinueCalendar: Bool {
        guard let wizard else { return false }
        switch wizard.pick {
        case .new:
            return !wizard.newName.trimmingCharacters(in: .whitespaces).isEmpty
        case .existing(let url):
            guard let chosen = wizard.calendars.first(where: { $0.url == url }) else { return false }
            return !chosen.tooLarge && !chosen.linked
        }
    }

    private var newCalendarRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                store.pickCalendar(.new)
            } label: {
                HStack {
                    Text("Create a new calendar").foregroundStyle(PaiPalette.Semantic.textStrong)
                    Spacer()
                    if wizard?.pick == .new { Image(systemName: "checkmark") }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if wizard?.pick == .new {
                TextField("Name", text: newName)
                    .textFieldStyle(.roundedBorder)
                Text("It is made empty, on your calendar account, and shows no busy time. Recommended.")
                    .font(.footnote).foregroundStyle(PaiPalette.Semantic.textMuted)
            }
        }
    }

    private var newName: Binding<String> {
        Binding(get: { wizard?.newName ?? "" }, set: { store.setNewName($0) })
    }

    private func calendarRow(_ calendar: TodoCalendarChoice) -> some View {
        Button {
            store.pickCalendar(.existing(calendar.url))
        } label: {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(calendar.name).foregroundStyle(PaiPalette.Semantic.textStrong)
                    ForEach(calendarNotes(calendar), id: \.self) { note in
                        Text(note).font(.footnote).foregroundStyle(PaiPalette.Semantic.textMuted)
                    }
                }
                Spacer()
                if wizard?.pick == .existing(calendar.url) { Image(systemName: "checkmark") }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(calendar.tooLarge || calendar.linked || !calendar.writable || !calendar.holdsEvents)
    }

    private func calendarNotes(_ calendar: TodoCalendarChoice) -> [String] {
        var notes: [String] = []
        if calendar.url == wizard?.made?.url { notes.append("Made a moment ago, empty.") }
        if let items = calendar.items { notes.append(items == 1 ? "1 item" : "\(items) items") }
        if calendar.sharedWith > 0 { notes.append("Shared with \(calendar.sharedWith) people") }
        if calendar.linked { notes.append("Already connected") }
        if !calendar.writable { notes.append("Read-only") }
        if calendar.tooLarge {
            notes.append("Over \(store.answer?.limits.calendarItems ?? 5000) items: too large to sync")
        } else if let items = calendar.items, items > 0, !calendar.linked {
            notes.append("Not empty: its events are left alone unless you choose otherwise in step 4")
        }
        return notes
    }

    // MARK: 3 What goes in

    /// Tags of the chosen list, in the list's spelling.
    private var listTags: [String] {
        tags.filter { $0.listId == wizard?.listId }.map(\.name)
    }

    private var tagIsUnknown: Bool {
        TodoCalendarTag.isUnknown(wizard?.tag ?? "", in: listTags)
    }

    private var scopeStep: some View {
        Form {
            if let note = wizard?.createdNote, wizard?.revising != true {
                Section { Text(note).font(.footnote) }
            }
            Section {
                Picker("List", selection: listChoice) {
                    ForEach(lists) { list in
                        Text(list.locked ? "\(list.name) (locked)" : list.name).tag(list.id)
                    }
                }
                TextField("Only todos with this tag (optional)", text: tagText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                tagNotes
            } header: {
                Text("Step 3 of 4 · What goes in")
            } footer: {
                Text(
                    "Open todos with a day appear in “\(wizard?.calendarName ?? "")”: all-day without a time, a block with one. Dragging, resizing or renaming an event changes the todo."
                )
            }
            Section {
                Toggle("Done todos stay, marked ✓", isOn: keepDone)
                Toggle("New events become todos", isOn: importNew)
                Picker("Deleting an event", selection: onDeleted) {
                    Text("Takes the day off the todo").tag(TodoCalendarOnDeleted.unschedule)
                    Text("Deletes the todo").tag(TodoCalendarOnDeleted.delete)
                }
            }
            problem(wizard?.problem)
            Section {
                Button(wizard?.busy == true ? "Preparing the preview…" : "Show the preview") {
                    Task { await store.continueFromScope(knownTags: listTags) }
                }
                .disabled(wizard?.busy == true || (wizard?.listId.isEmpty ?? true) || tagIsUnknown)
                Button(wizard?.revising == true ? "Back to the preview" : "Back") {
                    if wizard?.revising == true { store.backToPreview() } else { store.backToCalendars() }
                }
            } footer: {
                Text("The preview shows what would happen. Nothing is written until you start.")
            }
        }
    }

    /// What the tag field says about itself: a tag the list lacks, a list with no tags, and the
    /// list's tags to pick from.
    @ViewBuilder private var tagNotes: some View {
        let typed = wizard?.tag ?? ""
        if tagIsUnknown {
            Text(
                "This list has no tag “\(typed.trimmingCharacters(in: .whitespaces))”. Pick one below or empty the field."
            )
            .font(.footnote).foregroundStyle(PaiPalette.Semantic.errorText)
        }
        if listTags.isEmpty {
            Text("This list has no tags yet, so every open todo with a day of the list goes in.")
                .font(.footnote).foregroundStyle(PaiPalette.Semantic.textMuted)
        }
        let suggestions = TodoCalendarTag.suggestions(for: typed, in: listTags)
        if !suggestions.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(suggestions, id: \.self) { name in
                        Button(name) { store.setScope(tag: name) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
            }
            .accessibilityLabel("Tags of this list")
        }
    }

    private var listChoice: Binding<String> {
        Binding(get: { wizard?.listId ?? "" }, set: { store.setScope(listId: $0) })
    }

    private var tagText: Binding<String> {
        Binding(get: { wizard?.tag ?? "" }, set: { store.setScope(tag: $0) })
    }

    private var keepDone: Binding<Bool> {
        Binding(
            get: { wizard?.options.keepDone ?? true },
            set: { value in
                var next = wizard?.options ?? TodoCalendarOptions()
                next.keepDone = value
                store.setScope(options: next)
            })
    }

    private var importNew: Binding<Bool> {
        Binding(
            get: { wizard?.options.importNew ?? true },
            set: { value in
                var next = wizard?.options ?? TodoCalendarOptions()
                next.importNew = value
                store.setScope(options: next)
            })
    }

    private var onDeleted: Binding<TodoCalendarOnDeleted> {
        Binding(
            get: { wizard?.options.onDeleted ?? .unschedule },
            set: { value in
                var next = wizard?.options ?? TodoCalendarOptions()
                next.onDeleted = value
                store.setScope(options: next)
            })
    }

    // MARK: 4 Preview

    private var previewStep: some View {
        Form {
            staleSection
            if let preview = wizard?.preview {
                previewSections(preview)
            } else if wizard?.busy == true {
                Section { Text("Reading the calendar…").foregroundStyle(PaiPalette.Semantic.textMuted) }
            }
            problem(wizard?.problem)
            Section {
                Button(wizard?.busy == true ? "Working…" : "Start syncing") { Task { await store.start() } }
                    .disabled(wizard?.canStart != true)
                Button("Read it again") { Task { await store.refreshPreview() } }
                    .disabled(wizard?.busy == true)
                Button("Back: change the list or options") { store.backFromPreview() }
                    .disabled(wizard?.busy == true)
            } footer: {
                Text(
                    "Discarding removes this connection before it started. Nothing is written to your todos or the calendar, and the calendar stays in your account. \(TodoCalendarWords.phoneSyncHelp)"
                )
            }
        }
    }

    @ViewBuilder private var staleSection: some View {
        switch wizard?.stale {
        case .moved:
            Section {
                Text("This changed while you were reading")
                    .font(.headline).foregroundStyle(PaiPalette.Semantic.warningText)
                Text(TodoCalendarProblem.sentence(code: "preview_stale", server: "")).font(.footnote)
            }
        case .chosen:
            Section {
                Text("Here is what your choice does").font(.headline)
                Text("Nothing has started. Read the list below, then press Start syncing.").font(.footnote)
            }
        case nil:
            EmptyView()
        }
    }

    @ViewBuilder private func previewSections(_ preview: TodoCalendarPreview) -> some View {
        Section {
            TodoCalendarPreviewRows(preview: preview)
        } header: {
            Text("Step 4 of 4 · Read this before anything is written")
        } footer: {
            Text(
                "Nothing is written to your todos or to “\(wizard?.link?.calendarName ?? "")” until you press Start syncing."
            )
        }
        existingSection
        if !preview.leftAlone.isEmpty { leftAloneSection(preview) }
        zoneSection(preview)
        if let other = preview.otherConnection { otherSection(other) }
    }

    private func zoneSection(_ preview: TodoCalendarPreview) -> some View {
        Section {
            NavigationLink {
                TodoGeneralSettings()
            } label: {
                LabeledContent("Times are read in", value: preview.timezone)
            }
            if let warning = preview.zoneWarning {
                Text(warning).font(.footnote).foregroundStyle(PaiPalette.Semantic.warningText)
            }
            if preview.sharedWith > 0 {
                Text(
                    "Shared with \(preview.sharedWith) people. They will see the titles of your todos in this calendar."
                )
                .font(.footnote).foregroundStyle(PaiPalette.Semantic.warningText)
            }
        }
    }

    /// What starting does with events already in the calendar. Once offered the choice stays, also
    /// when the preview drawn for it has nothing left to import; choosing reads the preview again.
    @ViewBuilder private var existingSection: some View {
        if (wizard?.offered ?? 0) > 0 {
            Section {
                Picker("Events already there", selection: existing) {
                    Text("Leave them alone (recommended)").tag(TodoCalendarExisting.leave)
                    Text("Events from today on become todos (\(wizard?.offered ?? 0))").tag(
                        TodoCalendarExisting.fromToday)
                }
                .pickerStyle(.inline)
                .labelsHidden()
                .disabled(wizard?.busy == true)
            } header: {
                Text("Events already in the calendar")
            } footer: {
                Text("Past events are always left alone.")
            }
        } else {
            Section { Text("Events already in the calendar are left alone.").font(.footnote) }
        }
    }

    private var existing: Binding<TodoCalendarExisting> {
        Binding(
            get: { wizard?.existing ?? .leave },
            set: { value in Task { await store.chooseExisting(value) } })
    }

    private func leftAloneSection(_ preview: TodoCalendarPreview) -> some View {
        Section("Left alone") {
            TodoCalendarLeftAloneGroups(groups: preview.leftAlone)
        }
    }

    private func otherSection(_ other: TodoCalendarOtherConnection) -> some View {
        Section {
            Text(otherText(other)).font(.footnote)
            Toggle("They are left alone; start anyway", isOn: besideOther)
        } header: {
            Text("Another connection already writes todo events into this calendar")
        } footer: {
            Text("A connection started this way does not turn new events into todos.")
        }
    }

    private func otherText(_ other: TodoCalendarOtherConnection) -> String {
        let newest = other.newest.map { ", the newest changed \(TodoCalendarWords.ago($0))" } ?? ""
        return "\(other.count) events here belong to todos of another connection\(newest)."
    }

    private var besideOther: Binding<Bool> {
        Binding(get: { wizard?.besideOther ?? false }, set: { store.chooseBesideOther($0) })
    }
}
