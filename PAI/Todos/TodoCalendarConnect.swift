import PAIKit
import SwiftUI

/// The four connect steps, one form each: the account, the calendar, what goes in, and the
/// preview that is read before anything is written.
struct TodoCalendarConnect: View {
    let store: TodoCalendarStore
    let lists: [TodoList]

    // The password lives here while the sign-in is tried and is cleared once it went through (or
    // the screen goes); the store only ever receives it as an argument.
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""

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

    private var accountStep: some View {
        Form {
            Section {
                TextField("Server address", text: $address)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("User name", text: $username)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("App password", text: $password)
                    .textContentType(.password)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("Step 1 of 4 · Your calendar account")
            } footer: {
                Text(
                    "A host name is enough, for example cloud.example.com. Use an app password, not your main one: make it in your provider's security settings (Nextcloud: Personal settings, Security; iCloud: appleid.apple.com, App-Specific Passwords). It is sent to the server you name and kept there, sealed."
                )
            }
            suggestedHosts
            problem(wizard?.problem)
            Section {
                Button(wizard?.busy == true ? "Signing in…" : "Continue") { signIn() }
                    .disabled(!canSignIn)
            }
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
            Section {
                newCalendarRow
                ForEach(wizard?.calendars ?? []) { calendar in
                    calendarRow(calendar)
                }
            } header: {
                Text("Step 2 of 4 · Which calendar")
            } footer: {
                Text(hostsLine)
            }
            problem(wizard?.problem)
            Section {
                Button(wizard?.busy == true ? "Working…" : "Continue") { Task { await store.continueFromCalendar() } }
                    .disabled(wizard?.busy == true || !canContinueCalendar)
                Button("Back") { store.backToAccount() }
            }
        }
    }

    private var hostsLine: String {
        let hosts = wizard?.account?.hosts ?? []
        return hosts.isEmpty ? "" : "Your password is sent to: \(hosts.joined(separator: ", "))."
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
                Text("It is made empty, on your calendar account, and shows no busy time.")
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
        if let items = calendar.items { notes.append(items == 1 ? "1 item" : "\(items) items") }
        if calendar.sharedWith > 0 { notes.append("Shared with \(calendar.sharedWith) people") }
        if calendar.linked { notes.append("Already synced") }
        if !calendar.writable { notes.append("Read-only") }
        if calendar.tooLarge {
            notes.append("Over \(store.answer?.limits.calendarItems ?? 5000) items: too large to sync")
        } else if let items = calendar.items, items > 0, !calendar.linked {
            notes.append("Not empty: its events are left alone unless you choose otherwise in step 4")
        }
        return notes
    }

    // MARK: 3 What goes in

    private var scopeStep: some View {
        Form {
            if let note = wizard?.createdNote {
                Section { Text(note).font(.footnote) }
            }
            Section {
                Picker("List", selection: listChoice) {
                    ForEach(lists) { list in
                        Text(list.name).tag(list.id)
                    }
                }
                TextField("Only todos with the tag (optional)", text: tagText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("Step 3 of 4 · What goes in")
            } footer: {
                Text("Every open todo with a day in this list appears as an event. A tag narrows it.")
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
                Button(wizard?.busy == true ? "Working…" : "Continue to the preview") {
                    Task { await store.continueFromScope() }
                }
                .disabled(wizard?.busy == true || (wizard?.listId.isEmpty ?? true))
                Button("Back") { store.backToCalendars() }
            } footer: {
                Text("The preview shows what would happen. Nothing is written until you start.")
            }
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
            if wizard?.stale == true {
                Section {
                    Text("Things changed while you looked. This is the new preview.")
                        .foregroundStyle(PaiPalette.Semantic.warningText)
                }
            }
            if let preview = wizard?.preview {
                previewSections(preview)
            }
            problem(wizard?.problem)
            Section {
                Button(wizard?.busy == true ? "Working…" : "Start syncing") { Task { await store.start() } }
                    .disabled(wizard?.canStart != true)
                Button("Check again") { Task { await store.refreshPreview() } }
                    .disabled(wizard?.busy == true)
                Button("Back") { Task { await store.backFromPreview() } }
                    .disabled(wizard?.busy == true)
            } footer: {
                Text(TodoCalendarWords.phoneSyncHelp)
            }
        }
    }

    @ViewBuilder private func previewSections(_ preview: TodoCalendarPreview) -> some View {
        Section {
            Text("\(preview.creates) todos will appear in the calendar.").font(.headline)
            TodoCalendarPreviewRows(preview: preview)
        } header: {
            Text("Step 4 of 4 · Read this first")
        }
        zoneSection(preview)
        existingSection(preview)
        if !preview.leftAlone.isEmpty { leftAloneSection(preview) }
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
                Text("This calendar is shared with \(preview.sharedWith) people. They will see these titles.")
                    .font(.footnote).foregroundStyle(PaiPalette.Semantic.warningText)
            }
        }
    }

    @ViewBuilder private func existingSection(_ preview: TodoCalendarPreview) -> some View {
        if preview.importable > 0 {
            Section {
                Picker("Events already there", selection: existing) {
                    Text("Leave them alone").tag(TodoCalendarExisting.leave)
                    Text("From today on become todos (\(preview.importable))").tag(TodoCalendarExisting.fromToday)
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("Events already in the calendar")
            } footer: {
                Text("Past events are always left alone.")
            }
        }
    }

    private var existing: Binding<TodoCalendarExisting> {
        Binding(get: { wizard?.existing ?? .leave }, set: { store.chooseExisting($0) })
    }

    private func leftAloneSection(_ preview: TodoCalendarPreview) -> some View {
        Section("Left alone") {
            ForEach(preview.leftAlone) { group in
                DisclosureGroup("\(group.count) · \(TodoCalendarWords.leftAlone(group.reason))") {
                    ForEach(group.items) { item in
                        Text(item.title)
                    }
                }
            }
        }
    }

    private func otherSection(_ other: TodoCalendarOtherConnection) -> some View {
        Section {
            Text(otherText(other)).font(.footnote)
            Toggle("They are left alone; start anyway", isOn: besideOther)
        } header: {
            Text("Another connection uses this calendar")
        } footer: {
            Text("Started this way, the link does not turn new events into todos.")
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
