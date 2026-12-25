import PAIKit
import SwiftUI

/// How the add sheet takes words: one line read by the parser, or plain words, typed or
/// dictated, read by a model into one or several todos.
enum TodoAddMode: Equatable {
    case line, describe
}

/// The section of the desk a todo is added into: its divider (nil for the cards above the first
/// one) and the words the sheet's heading names it by.
struct TodoAddDeskSection: Equatable {
    let dividerId: String?
    let title: String
}

/// The sheet a todo is made in: a panel from the bottom that sits on the keyboard. The line is
/// read by the server's parser while typing: a word it reads as a field is marked in the line and
/// stays marked while typing goes on, and what it reads, the open view's defaults (dashed, a
/// tap leaves one off) and what the pickers chose show as chips in one place. A tap on a field's
/// icon puts its picker where the keyboard was, with the line kept as typed. The description is
/// written in the panel itself, under the line.
///
/// The keyboard's Return key is Send: it adds the todo and leaves the sheet open with the line
/// ready for the next one and the view's defaults back in place, as the round arrow does. While
/// the caret is in a word starting with # or @, the row of field icons above the keyboard shows the
/// person's tags instead, narrowing as the word is typed; a tap writes one out. A tag chip that
/// names a tag the person does not have yet says "new". A note above the sheet opens the todo just
/// made. What is typed is kept on the device until it is sent or discarded, and closing with words
/// typed asks first.
///
/// Opened on a todo (`parent`) it adds subtasks, with everything a todo's sheet can do. The
/// sparkle switches to describing: plain words go to a model when sent, and every todo it reads
/// is queued as one change.
struct TodoAddSheet: View {
    let todos: TodosStore
    @State var draft: TodoCaptureDraft
    /// The page it is added on: its view's defaults and its list apply, and the new row shows there.
    var place: TodoCreatePlace = .anywhere
    /// What the heading names the place by: the page's title.
    var placeName: String?
    /// The todo subtasks are added under.
    var parent: Todo?
    var deskSection: TodoAddDeskSection?
    /// A line already typed when the sheet opens.
    var initialText: String?
    var initialMode: TodoAddMode = .line
    /// Asked to open a todo just added, once this sheet has left.
    var onOpen: (String) -> Void = { _ in }
    /// Told what plain words became, so whoever presented the sheet can open the first todo.
    var onComposed: (TodosComposed) -> Void = { _ in }

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var mode: TodoAddMode = .line
    @State private var titleFocused = false
    @State private var describeFocused = false
    @State private var dismissed: Set<String> = []
    @State private var details = ""
    @State private var picks = TodoAddDraft()
    @State private var files: [StagedAttachment] = []
    /// A small picture per held image, by the file's id.
    @State private var thumbnails: [UUID: UIImage] = [:]
    @State private var preview: FilePreviewTarget?
    @State private var picker: TodoPicker?
    @State private var pickerStep: TodoPickerPanel.Step?
    @State private var notice: Notice?
    @State private var asking = false
    @State private var restored = false
    @State private var shown = false
    @State private var editingDetails = false
    @State private var detailsFocused = false
    @State private var pickingPhoto = false
    @State private var pickingFile = false
    @State private var reading = false
    @State private var failure: TodosComposeFailure?
    /// The line and the caret in it, as the field last reported them.
    @State private var lineCaret: TodoLineCaret?
    /// The next edit the field makes to the line: a tag written out, a tag marker typed.
    @State private var lineEdit: TodoLineEdit?
    /// The tag row was closed for the word the caret is in.
    @State private var tagRowOff = false
    /// A fixture launch shows the tag row with the keyboard down, for the word at the line's end.
    @State private var fixtureCaret = false
    /// The todo is made encrypted: its words are sealed here and never read by the server's parser.
    @State private var sealed = false

    /// What the sheet says above itself about the todo just sent.
    private struct Notice: Identifiable, Equatable {
        enum Kind: Equatable {
            case added(todoId: String?, changeId: String)
            case info
            /// The server refused it: the words can be put back into the line.
            case refused(words: String)
        }

        let id = UUID()
        let text: String
        let kind: Kind
    }

    /// The plain words' own draft: dictation writes into it like into a session's composer, and
    /// it stays on this device.
    static let describeKey = DraftKey.local("todos-compose")

    private var drafts: DraftStore? { environment.connection?.drafts }

    private var kept: TodoEntryDrafts { environment.todoEntryDrafts }

    private var keptKey: String {
        parent.map { TodoEntryDrafts.subtaskKey(parent: $0.id) } ?? TodoEntryDrafts.pageKey
    }

    private var dictation: ComposerDictation? {
        guard let voice = environment.connection?.voice else { return nil }
        return ComposerDictation(controller: voice, draftKey: Self.describeKey)
    }

    /// The plain words: the describe mode's own draft.
    private var plainWords: Binding<String> {
        guard let drafts else { return .constant("") }
        return Binding(
            get: { drafts.draft(for: Self.describeKey).text },
            set: { drafts.setDraftText(key: Self.describeKey, text: $0) })
    }

    private var words: String { mode == .line ? draft.text : plainWords.wrappedValue }

    private var today: String { todos.personsToday }

    /// The parser's last answer, kept while the next one is on its way so nothing under the
    /// line comes and goes between keystrokes. Sending never uses it for other text (`take`). An
    /// encrypted todo's words are not read, so none applies to it.
    private var answer: TodosParseAnswer? { sealed ? nil : draft.answer }

    /// Whether the todo can be made encrypted here: the key is on this phone and it lands in a
    /// personal list (a shared one never holds an encrypted todo).
    private var canSeal: Bool {
        guard mode == .line, todos.key != nil else { return false }
        let listId =
            parent?.listId ?? picks.list ?? place.defaults?.list ?? place.listId ?? todos.me?.prefs?.defaultListId
        return TodoSealedOps.canHold(todos.lists.first { $0.id == listId })
    }

    /// What the sheet holds, as it is kept on the device.
    private var entry: TodoEntryDraft {
        var entry = TodoEntryDraft()
        entry.text = draft.text
        entry.description = details
        entry.picks = picks
        entry.dismissed = dismissed.sorted()
        return entry
    }

    private func listName(_ id: String) -> String? { todos.lists.first { $0.id == id }?.name }

    /// The view's defaults still on this todo, what the line read and what the pickers chose.
    private var chips: [TodoAddChip] {
        guard mode == .line else { return [] }
        return TodoAddChip.all(
            place: place, dismissed: dismissed, answer: answer, draft: picks, today: today, listName: listName
        )
        .filter { $0.kind != "parent" }
    }

    /// The fields the todo will get if it is sent now.
    private var values: TodoEntryValues {
        TodoEntryValues(
            create: TodoCreate.preview(
                title: draft.text, answer: answer, place: place, dismissed: dismissed, picks: picks, today: today))
    }

    /// The words that will move to the description, dimmed while typing.
    private var overflow: [Range<Int>] { TodoTitles.overflow(of: draft.text, tokens: draft.marks) }

    /// The words read as fields, in the colours their chips wear.
    private var marks: [TodoTitleField.Mark] {
        (sealed ? [] : draft.marks).map { token -> TodoTitleField.Mark in
            let tone: (fill: Color, ink: Color)
            switch token.kind {
            case "tag":
                let color = tagColor(token.value.stringValue ?? String(token.display.drop { $0 == "#" || $0 == "@" }))
                tone = (color.chip, color.chipText)
            case "horizon":
                let color = TodoHorizonMark.of(
                    token.value.stringValue.flatMap { TodoHorizon.knownValues[$0] } ?? .whenever
                )
                .color
                tone = (color.chip, color.chipText)
            case "when", "duration":
                tone = (PaiPalette.primary500.opacity(0.16), PaiPalette.primary500)
            default:
                tone = (PaiPalette.Semantic.raisedSurface, PaiPalette.Semantic.textPrimary)
            }
            return TodoTitleField.Mark(range: token.start..<token.end, fill: UIColor(tone.fill), ink: UIColor(tone.ink))
        }
    }

    // MARK: - Tags offered while typing

    /// The tag word the caret is in, while the line is typed into and the person's tags are known.
    private var tagWord: TodoTagSuggest.Word? {
        guard mode == .line, picker == nil, todos.me != nil, titleFocused || fixtureCaret,
            let lineCaret, lineCaret.text == draft.text, let offset = lineCaret.offset
        else { return nil }
        return TodoTagSuggest.word(in: draft.text, caret: offset)
    }

    /// The tags of the list the todo goes into, every list's while it has none.
    private var knownTags: [TodoTagSuggest.Known] {
        TodoTagSuggest.known(todos.me?.tags ?? [], listId: values.listId)
    }

    /// What the row offers for the word: the todo's other tags (picked, typed elsewhere in the
    /// line, a view's default still on) are left out.
    private var tagItems: [TodoTagSuggest.Item] {
        guard let tagWord else { return [] }
        let viewTags = (place.defaults?.tags ?? []).filter { !dismissed.contains("tag:\($0)") }
        let typed = TodoTagSuggest.typedTags(in: draft.text, except: tagWord)
        return TodoTagSuggest.items(for: tagWord, known: knownTags, onTodo: picks.tags + viewTags + typed)
    }

    private var suggesting: Bool { tagWord != nil && !tagRowOff && !tagItems.isEmpty }

    /// Unknown is not new: before `/me` has answered no tag is called new.
    private func isNewTag(_ name: String) -> Bool {
        todos.me != nil && TodoTagSuggest.isNew(name, known: knownTags)
    }

    /// A tap on an entry of the row: the word becomes that tag, the keyboard stays up.
    private func acceptTag(_ item: TodoTagSuggest.Item) {
        guard let tagWord else { return }
        lineEdit = TodoLineEdit(
            text: draft.text, insertion: TodoTagSuggest.insertion(of: item.name, for: tagWord, in: draft.text))
    }

    private func caretMoved(_ caret: TodoLineCaret) {
        if fixtureCaret { return }
        lineCaret = caret
    }

    /// What the row saw, into the on-device diagnostics log: whether swipe typing and dictation
    /// after a marker arrive as one word is only known from a phone.
    private func logTagWord(_ word: TodoTagSuggest.Word?) {
        let seen = word.map { "\($0.sigil)\($0.prefix) at \($0.start)..<\($0.end)" } ?? "none"
        let offset = lineCaret?.offset.map { (at: Int) -> String in String(at) } ?? "-"
        let around = lineCaret.map { String($0.text.suffix(24)) } ?? ""
        AppVoiceDiagnosticsLog.shared.log(
            .info, "todo-tags", "word \(seen), caret \(offset), line ends \"\(around)\", rows \(tagItems.count)")
    }

    private func tagRowShown(_ shown: Bool) {
        if shown, UIAccessibility.isVoiceOverRunning {
            UIAccessibility.post(notification: .announcement, argument: "Tag suggestions")
        }
    }

    private var canSend: Bool {
        !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !reading
            && dictation?.wordsAreOnTheWay != true
    }

    private var heading: String {
        if let parent { return "Subtask of · \(parent.title)" }
        if mode == .describe { return "Describe it" }
        if let deskSection { return "New todo · \(deskSection.title)" }
        return placeName.map { "New todo · \($0)" } ?? "New todo"
    }

    /// As tall as the keyboard was, so the block above does not move when a picker takes its place.
    private var pickerHeight: CGFloat { max(260, TodoKeyboard.shared.lastHeight - TodoKeyboard.homeIndicatorInset) }

    /// Built in steps, each a short chain with its values typed beforehand: as one chain the
    /// sheet is more than the type checker takes in one expression.
    var body: some View {
        tagFacts(on: facts(on: viewer(on: lifecycle)))
            .recordScreen(draftKey: Self.describeKey)
    }

    /// The held files' viewer over the sheet. It takes the keyboard; the line gets it back.
    private func viewer(on sheet: some View) -> some View {
        let shownPreview: UUID? = preview?.id
        return
            sheet
            .filePreview($preview)
            .onChange(of: shownPreview) { (_: UUID?, shown: UUID?) in
                if shown == nil { returnKeyboardToLine() }
            }
    }

    private func returnKeyboardToLine() {
        if mode == .line, picker == nil, !editingDetails { titleFocused = true }
    }

    /// What the sheet says about itself to a fixture run.
    private func tagFacts(on sheet: some View) -> some View {
        let items: [TodoTagSuggest.Item] = suggesting ? tagItems : []
        let newEntry: Bool = items.contains { (item: TodoTagSuggest.Item) -> Bool in item.kind == .new }
        let newChips: Int = chips.filter { (chip: TodoAddChip) -> Bool in chip.kind == "tag" && isNewTag(chip.label) }
            .count
        return
            sheet
            .fixtureFact("todosAddTagRow", String(items.count))
            .fixtureFact("todosAddTagRowNew", newEntry ? "1" : "0")
            .fixtureFact("todosAddNewTags", String(newChips))
    }

    private func facts(on sheet: some View) -> some View {
        let chips: [TodoAddChip] = self.chips
        let modeName: String = mode == .line ? "line" : "describe"
        let horizonChip: TodoAddChip? = chips.first(where: { (chip: TodoAddChip) -> Bool in chip.kind == "horizon" })
        let horizon: String = horizonChip?.label ?? ""
        let defaults: Int = chips.filter({ (chip: TodoAddChip) -> Bool in chip.dismissKey != nil }).count
        let wordCount: Int = words.split(separator: " ").count
        let pickerName: String = picker?.rawValue ?? ""
        let description: String = editingDetails ? "open" : "closed"
        let first =
            sheet
            .fixtureFact("todosAddMode", modeName)
            .fixtureFact("todosAddChips", String(chips.count))
            .fixtureFact("todosAddHorizon", horizon)
            .fixtureFact("todosAddDefaults", String(defaults))
            .fixtureFact("todosAddWords", String(wordCount))
        return
            first
            .fixtureFact("todosAddPicker", pickerName)
            .fixtureFact("todosAddDimmed", String(overflow.count))
            .fixtureFact("todosAddMarks", String(draft.marks.count))
            .fixtureFact("todosAddDescription", description)
            .fixtureFact("todosAddFiles", String(files.count))
    }

    /// The work that runs while the sheet is up: reading the line, restoring what was kept,
    /// clearing the notice, keeping what is typed.
    private var lifecycle: some View {
        let noticeId: UUID? = notice?.id
        return
            sheetBody
            .task(id: draft.text) {
                try? await Task.sleep(for: .seconds(TodoCaptureDraft.debounceSeconds))
                guard !Task.isCancelled, !sealed else { return }
                // On its own, so the next keystroke does not cancel it: its answer is placed on the
                // line as typed since, and the words it read are marked while typing goes on.
                Task { await draft.read() }
            }
            .task { restore() }
            .task(id: noticeId) {
                guard notice != nil else { return }
                try? await Task.sleep(for: .seconds(6))
                guard !Task.isCancelled else { return }
                withAnimation { notice = nil }
            }
            .onChange(of: entry) { (_: TodoEntryDraft, entry: TodoEntryDraft) in
                if restored { kept.keep(entry, for: keptKey) }
            }
            .onChange(of: tagWord) { (old: TodoTagSuggest.Word?, word: TodoTagSuggest.Word?) in
                // Closing the row holds for one word; the next one offers again.
                if old?.start != word?.start { tagRowOff = false }
                logTagWord(word)
            }
            .onChange(of: suggesting) { (_: Bool, shown: Bool) in tagRowShown(shown) }
    }

    /// In a wide window the sheet is a card in the middle of what the keyboard leaves.
    private var isCard: Bool { DeviceKind.hasWideWindow }

    private var sheetBody: some View {
        ZStack(alignment: isCard ? .center : .bottom) {
            Color.black.opacity(shown ? 0.4 : 0)
                .ignoresSafeArea()
                .onTapGesture(perform: requestClose)
                .accessibilityLabel("Close")
            VStack(spacing: 8) {
                if let notice { noticeView(notice) }
                panel
            }
            // A panel over the keyboard, not a band across an iPad's whole width.
            .readableColumn(640)
        }
        .presentationBackground(.clear)
        .confirmationDialog("Discard this todo?", isPresented: $asking, titleVisibility: .visible) {
            Button("Discard this todo", role: .destructive) { close(discarding: true) }
            Button("Keep typing", role: .cancel) { titleFocused = picker == nil }
        } message: {
            Text("What you typed here is not saved as a todo yet.")
        }
        .sheet(isPresented: $pickingPhoto) { PhotoAttachmentPicker { (picked: [StagedAttachment]) in hold(picked) } }
        .sheet(isPresented: $pickingFile) { FileAttachmentPicker { (picked: [StagedAttachment]) in hold(picked) } }
    }

    /// What was kept from last time comes back, unless the sheet was opened with words of its own.
    private func restore() {
        let held = kept.draft(for: keptKey)
        if let initialText {
            draft.text = initialText
        } else if draft.text.isEmpty {
            draft.text = held.text
        }
        details = held.description
        picks = held.picks
        dismissed = Set(held.dismissed)
        restored = true
        mode = parent == nil ? initialMode : .line
        // Under an encrypted todo a subtask starts encrypted too.
        sealed = canSeal && parent?.isEncrypted == true
        if mode == .describe, let initialText, plainWords.wrappedValue.isEmpty { plainWords.wrappedValue = initialText }
        withAnimation(.easeOut(duration: 0.25)) { shown = true }
        #if DEBUG
            if let name = PaiFixtureLaunch.requestedTodosPicker() {
                if name == "nudge" {
                    picker = .when
                    pickerStep = .nudge
                } else {
                    picker = TodoPicker(rawValue: name)
                }
            }
            if let count = PaiFixtureLaunch.requestedTodosFiles() { hold(Self.fixtureFiles(count)) }
            if initialText != nil, PaiFixtureLaunch.requestedTodosAdd() != nil {
                lineCaret = TodoLineCaret(text: draft.text, offset: draft.text.utf16.count)
                fixtureCaret = true
            }
            if let text = PaiFixtureLaunch.requestedTodosDetails() {
                details = text
                openDetails()
                return
            }
        #endif
        // A sheet opened with its words already there shows them and their chips whole;
        // otherwise the keyboard comes up for typing.
        if initialText == nil, picker == nil {
            titleFocused = mode == .line
            describeFocused = mode == .describe
        }
    }

    // MARK: - The panel

    @ViewBuilder private var panelGround: some View {
        if isCard {
            RoundedRectangle(cornerRadius: 22).fill(PaiPalette.Semantic.panelBackground)
        } else {
            UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22)
                .fill(PaiPalette.Semantic.panelBackground)
                .ignoresSafeArea(edges: .bottom)
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                grip
                if mode == .line { lineBlock } else { describeBlock }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 8)
            if let picker {
                Divider()
                TodoPickerPanel(picker: picker, editing: editing, startsAt: pickerStep) {
                    withAnimation(.easeOut(duration: 0.2)) { self.picker = nil }
                    titleFocused = true
                }
                .id(picker)
                .frame(height: pickerHeight)
            }
        }
        .background { panelGround }
    }

    /// The handle and the heading: pulling them down closes like the ✕.
    private var grip: some View {
        VStack(spacing: 6) {
            Capsule().fill(PaiPalette.Semantic.borderDefault).frame(width: 36, height: 5)
                .frame(maxWidth: .infinity)
            HStack {
                Text(heading)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(PaiPalette.Semantic.textMuted)
                    .lineLimit(1)
                Spacer()
                if canSeal { sealToggle }
                Button(action: requestClose) {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(PaiPalette.Semantic.textSecondary)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(PaiPalette.Semantic.raisedSurface))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 12).onEnded { drag in
                if drag.translation.height > 50 { requestClose() }
            })
    }

    /// Encrypt, as a capsule beside the heading: the rail keeps its room for the fields.
    private var sealToggle: some View {
        Button {
            sealed.toggle()
        } label: {
            Label(sealed ? "Encrypted" : "Encrypt", systemImage: sealed ? "lock.fill" : "lock.open")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(sealed ? Color.white : PaiPalette.Semantic.textSecondary)
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(Capsule().fill(sealed ? PaiPalette.primary500 : PaiPalette.Semantic.raisedSurface))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Encrypt this todo")
        .accessibilityAddTraits(sealed ? .isSelected : [])
        .accessibilityIdentifier("todo-add-encrypt")
    }

    @ViewBuilder private var lineBlock: some View {
        TodoTitleField(
            text: $draft.text, placeholder: parent == nil ? "What needs doing?" : "Subtask", dimmed: overflow,
            marks: marks, isFocused: titleFocused,
            onFocusChange: { focused in
                if titleFocused != focused { titleFocused = focused }
                if focused, picker != nil { withAnimation(.easeOut(duration: 0.2)) { picker = nil } }
            },
            onReturn: send, onPasteImages: { images in stage(images) },
            onCaret: { (caret: TodoLineCaret) in caretMoved(caret) }, edit: lineEdit)
        if !overflow.isEmpty {
            Label("The dimmed part goes to the top of the description", systemImage: "text.alignleft")
                .font(.caption)
                .foregroundStyle(PaiPalette.Semantic.textMuted)
        }
        if sealed {
            Label(
                "Encrypted: the words stay unread for dates and tags, so set those with the buttons below.",
                systemImage: "lock.fill"
            )
            .font(.caption)
            .foregroundStyle(PaiPalette.Semantic.textMuted)
        }
        if editingDetails {
            detailsEditor
        } else {
            Button(action: openDetails) {
                Label(detailsLine, systemImage: "text.alignleft")
                    .font(.subheadline)
                    .lineLimit(1)
                    .foregroundStyle(
                        details.isEmpty ? PaiPalette.Semantic.textFaint : PaiPalette.Semantic.textSecondary
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(details.isEmpty ? "Add a description" : "Description: \(detailsLine)")
        }
        heldFiles
        TodoFieldChips(
            chips: chips, tagColor: tagColor, isNewTag: { (name: String) -> Bool in isNewTag(name) }, onTap: tapChip)
        ForEach(draft.issues, id: \.self) { issue in
            Text(issue).font(.footnote).foregroundStyle(PaiPalette.Semantic.textSecondary)
        }
        if suggesting, let tagWord {
            TodoTagRail(
                word: tagWord, items: tagItems, tagColor: tagColor,
                onPick: { (item: TodoTagSuggest.Item) in acceptTag(item) }, onClose: { tagRowOff = true },
                onTagPicker: { openPicker(.tags) }
            ) {
                railEnd(describes: false)
            }
        } else {
            TodoFieldRail(
                editing: editing, open: picker, onPick: pickFromRail, onPhoto: { pickingPhoto = true },
                onFile: { pickingFile = true },
                onTagPicker: mode == .line ? { openPicker(.tags) } : nil
            ) {
                railEnd(describes: parent == nil)
            }
        }
    }

    /// The rail's right side. The tag row leaves out describing, so its chips get that room.
    @ViewBuilder private func railEnd(describes: Bool) -> some View {
        if describes {
            TodoRailButton(systemImage: "sparkles", label: "Describe it in plain words instead", action: switchMode)
        }
        if TodoKeyboard.shared.isUp {
            TodoRailButton(systemImage: "keyboard.chevron.compact.down", label: "Hide keyboard", action: lowerKeyboard)
        }
        TodoRailButton(
            systemImage: "arrow.up", label: parent == nil ? "Add todo" : "Add subtask", prominent: true,
            disabled: !canSend, action: send)
    }

    /// The description, written where its line was: the keyboard stays up and moves to it, and
    /// leaving it (the title, a picker, the keyboard put down) folds it back to its first line.
    private var detailsEditor: some View {
        TodoPlainTextEditor(
            text: $details, isFocused: detailsFocused, font: .preferredFont(forTextStyle: .subheadline),
            showsKeyboardBar: false, onPasteImages: { images in stage(images) },
            onFocusChange: { focused in detailsFocusChanged(focused) }
        )
        .frame(height: 112)
        .overlay(alignment: .topLeading) {
            if details.isEmpty {
                Text("Description")
                    .font(.subheadline)
                    .foregroundStyle(PaiPalette.Semantic.textFaint)
                    .padding(.top, 8)
                    .allowsHitTesting(false)
            }
        }
        .padding(.horizontal, 10)
        .background(RoundedRectangle(cornerRadius: 10).fill(PaiPalette.Semantic.insetBackground))
        .accessibilityLabel("Description")
    }

    private func detailsFocusChanged(_ focused: Bool) {
        guard !focused else { return }
        detailsFocused = false
        editingDetails = false
    }

    private func openDetails() {
        withAnimation(.easeOut(duration: 0.2)) { picker = nil }
        editingDetails = true
        detailsFocused = true
    }

    /// Pictures pasted into the line or the description wait with the todo as its files.
    private func stage(_ images: [PastedImage]) {
        hold(
            images.map {
                AttachmentCompression.stage(data: $0.data, filename: $0.filename, mimeType: $0.mimeType)
            })
    }

    /// The files waiting with this todo: a tap opens one, its cross leaves it out.
    private var heldFiles: TodoHeldFiles {
        let items: [TodoHeldFiles.Item] = files.map { (file: StagedAttachment) -> TodoHeldFiles.Item in
            TodoHeldFiles.Item(id: file.id.uuidString, name: file.filename, image: thumbnails[file.id])
        }
        let onOpen: (String) -> Void = { (id: String) in open(file: id) }
        let onRemove: (String) -> Void = { (id: String) in leaveOut(file: id) }
        return TodoHeldFiles(items: items, onOpen: onOpen, onRemove: onRemove)
    }

    private func leaveOut(file id: String) {
        files.removeAll { (file: StagedAttachment) -> Bool in file.id.uuidString == id }
        if let key = UUID(uuidString: id) { thumbnails.removeValue(forKey: key) }
    }

    /// Takes picked or pasted files. A picture keeps a small thumbnail in place of its full
    /// bitmap, which is what lets thirty of them wait here; the viewer reads the bytes.
    private func hold(_ picked: [StagedAttachment]) {
        for var file in picked {
            if let image = file.previewImage {
                thumbnails[file.id] = image.preparingThumbnail(of: TodoHeldFiles.thumbnailPixels) ?? image
                file.previewImage = nil
            }
            files.append(file)
        }
    }

    #if DEBUG
        /// Plain coloured pictures, for a fixture launch that shows the sheet holding many files.
        private static func fixtureFiles(_ count: Int) -> [StagedAttachment] {
            let size = CGSize(width: 240, height: 240)
            return (0..<max(0, count)).map { index in
                let hue = CGFloat(index % 12) / 12
                let data = UIGraphicsImageRenderer(size: size).pngData { context in
                    UIColor(hue: hue, saturation: 0.55, brightness: 0.85, alpha: 1).setFill()
                    context.fill(CGRect(origin: .zero, size: size))
                }
                return AttachmentCompression.stage(
                    data: data, filename: "picture-\(index + 1).png", mimeType: "image/png")
            }
        }
    #endif

    /// Shows a held file in the app's viewer: a picture or a PDF itself, anything else as a card
    /// that can hand it on.
    private func open(file id: String) {
        guard let file = files.first(where: { $0.id.uuidString == id }) else { return }
        preview = FilePreviewTarget(
            data: file.data, filename: file.filename, kind: AttachmentPreviewKind.of(contentType: file.mimeType))
    }

    private var detailsLine: String {
        let line = details.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return line.isEmpty ? "Description" : line
    }

    private func tagColor(_ name: String) -> TodoColor {
        TodoIdentity.tagColor(name, chosen: TodoIdentity.chosenTagColors(todos.me?.tags ?? []))
    }

    /// A default leaves this todo; any other chip opens the picker of its field.
    private func tapChip(_ chip: TodoAddChip) {
        if let key = chip.dismissKey {
            dismissed.insert(key)
        } else if let picker = TodoPicker.of(chipKind: chip.kind) {
            openPicker(picker)
        }
    }

    /// The line is kept as typed, the keyboard goes, and the picker sits where it was. The open
    /// picker's own icon brings the keyboard back.
    private func openPicker(_ next: TodoPicker) {
        pickerStep = nil
        if picker == next {
            withAnimation(.easeOut(duration: 0.2)) { picker = nil }
            titleFocused = true
            return
        }
        titleFocused = false
        TodoKeyboard.dismiss()
        withAnimation(.easeOut(duration: 0.2)) { picker = next }
    }

    /// A rail icon: # types the tag marker at the caret (the line's end when none is known) and
    /// leaves the keyboard up with the cursor after it, which brings up the tag row; inside a tag
    /// word whose row was closed it opens the row again. The other fields open their picker.
    private func pickFromRail(_ next: TodoPicker) {
        guard next == .tags, mode == .line else {
            openPicker(next)
            return
        }
        pickerStep = nil
        if tagWord != nil, tagRowOff {
            tagRowOff = false
            return
        }
        let text = draft.text
        let caret = lineCaret?.text == text ? lineCaret?.offset : nil
        lineEdit = TodoLineEdit(
            text: text, insertion: TodoTagSuggest.marker(in: text, caret: caret ?? text.utf16.count))
        withAnimation(.easeOut(duration: 0.2)) { picker = nil }
        titleFocused = true
    }

    private func lowerKeyboard() {
        titleFocused = false
        describeFocused = false
        detailsFocused = false
        TodoKeyboard.dismiss()
    }

    // MARK: - The fields

    /// What the pickers change: this sheet's choices, laid over the line and the view when sent.
    private var editing: TodoFieldEditing {
        TodoFieldEditing(
            values: values, today: today, isNew: true, canMove: parent == nil,
            setWhen: { when in picks.setWhen(when) },
            setLength: { minutes in
                guard var when = values.when, when.time != nil else { return }
                when.minutes = minutes
                picks.setWhen(when)
            },
            setSomeday: { on in
                picks.someday = on
                if on { picks.when = nil }
            },
            setRepeat: { picks.setRepeat($0) },
            setDeadline: { deadline in picks.setDeadline(deadline) },
            setHorizon: { picks.horizon = $0 },
            setTag: setTag,
            setList: { picks.list = $0 },
            setDesk: { on in
                picks.desk = on
                if !on { dismissed.insert("desk") } else { dismissed.remove("desk") }
            },
            addNudge: { picks.nudges.append(TodoFieldOps.nudgeSpec($0, id: TodosStore.uuidv7())) },
            removeNudge: { id in
                picks.nudges.removeAll { spec in
                    if case .object(let fields) = spec { return fields["id"] == .string(id) }
                    return false
                }
            })
    }

    /// A tag switched on is picked (or a view's tag taken back); one switched off leaves the
    /// picks, or is a view's tag left off this todo. A tag typed in the line stays with the line.
    private func setTag(_ name: String, _ on: Bool) {
        let lower = name.lowercased()
        let viewTag = (place.defaults?.tags ?? []).first { $0.lowercased() == lower }
        if on {
            if let viewTag, dismissed.contains("tag:\(viewTag)") {
                dismissed.remove("tag:\(viewTag)")
            } else if !picks.tags.contains(where: { $0.lowercased() == lower }) {
                picks.tags.append(name)
            }
        } else if picks.tags.contains(where: { $0.lowercased() == lower }) {
            picks.tags.removeAll { $0.lowercased() == lower }
        } else if let viewTag {
            dismissed.insert("tag:\(viewTag)")
        }
    }

    // MARK: - Sending and closing

    private func send() {
        switch mode {
        case .line: sendLine()
        case .describe: sendPlainWords()
        }
    }

    /// Queues the todo with its picks, its description and its files, and makes the sheet ready
    /// for the next one: an empty line, the view's defaults back, nothing picked.
    private func sendLine() {
        guard let taken = draft.take() else { return }
        let position = deskSection.map { TodoDeskSections.end(of: $0.dividerId, in: todos.deskItems) }
        let changeId: String
        if sealed, !canSeal {
            // A list picked since that cannot hold an encrypted todo: nothing is sent in the clear.
            draft.text = taken.text
            withAnimation {
                notice = Notice(text: "Only a personal list holds an encrypted todo.", kind: .info)
            }
            return
        }
        if sealed {
            // Never in the clear instead: without the key the words stay in the line.
            guard
                let sealedChange = todos.captureSealed(
                    text: taken.text, place: place, dismissed: dismissed, description: details, picks: picks,
                    deskPosition: position)
            else {
                draft.text = taken.text
                withAnimation {
                    notice = Notice(text: "The encryption key is no longer on this \(ThisDevice.name).", kind: .info)
                }
                return
            }
            changeId = sealedChange
        } else {
            changeId = todos.capture(
                text: taken.text, place: place, dismissed: dismissed, parsed: taken.answer, description: details,
                picks: picks, deskPosition: position)
        }
        let todoId = todos.createdTodoId(ofChange: changeId)
        if let todoId {
            for file in files {
                todos.attach(todoId: todoId, name: file.filename, contentType: file.mimeType, data: file.data)
            }
        }
        details = ""
        picks = TodoAddDraft()
        dismissed = []
        files = []
        thumbnails = [:]
        kept.discard(keptKey)
        pickerStep = nil
        withAnimation(.easeOut(duration: 0.2)) { picker = nil }
        titleFocused = true
        report(changeId, todoId: todoId, words: taken.text)
    }

    /// Says above the sheet how the todo went. A subtask shows in the list behind the sheet, so
    /// only one that did not go through is mentioned.
    private func report(_ changeId: String, todoId: String?, words: String) {
        Task {
            let outcome = await todos.outcome(of: changeId, timeout: 4)
            let next: Notice?
            switch outcome.settlement {
            case .applied:
                var text = "Added · \(outcome.title)"
                if parent == nil, let todoId, let view = await todos.viewLeaving(todoId: todoId, addedOn: place.page) {
                    text += " · not in \(view)"
                }
                next = parent == nil ? Notice(text: text, kind: .added(todoId: todoId, changeId: changeId)) : nil
            case .refused:
                next = Notice(text: outcome.message(keeper: .app), kind: .refused(words: words))
            case .waiting:
                next = Notice(text: outcome.message(keeper: .app), kind: .info)
            }
            withAnimation { notice = next }
        }
    }

    private func noticeView(_ notice: Notice) -> some View {
        HStack(spacing: 12) {
            Image(systemName: noticeIcon(notice.kind))
                .foregroundStyle(noticeIsError(notice.kind) ? PaiPalette.Semantic.errorText : PaiPalette.green500)
            Text(notice.text).font(.subheadline).lineLimit(2).foregroundStyle(PaiPalette.Semantic.textStrong)
            Spacer(minLength: 0)
            switch notice.kind {
            case .added(let todoId, let changeId):
                Button("Undo") { undo(changeId) }.font(.subheadline)
                if let todoId {
                    Button("Open") { open(todoId) }.font(.subheadline.weight(.semibold))
                }
            case .refused(let words):
                Button("Put back") {
                    if draft.text.isEmpty { draft.text = words } else { draft.text += " " + words }
                    self.notice = nil
                }
                .font(.subheadline.weight(.semibold))
            case .info:
                EmptyView()
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 46)
        .background(RoundedRectangle(cornerRadius: 14).fill(PaiPalette.Semantic.raisedSurface))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(PaiPalette.Semantic.borderDefault))
        .padding(.horizontal, 12)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func noticeIcon(_ kind: Notice.Kind) -> String {
        switch kind {
        case .added: "checkmark"
        case .info: "tray.and.arrow.down"
        case .refused: "exclamationmark.triangle"
        }
    }

    private func noticeIsError(_ kind: Notice.Kind) -> Bool {
        if case .refused = kind { return true }
        return false
    }

    private func undo(_ changeId: String) {
        Task {
            let outcome = await todos.undo(changeId: changeId)
            withAnimation { notice = outcome.message.map { Notice(text: $0, kind: .info) } }
        }
    }

    /// Opens the todo just added. What is typed for the next one stays kept for when the sheet
    /// is opened again.
    private func open(_ todoId: String) {
        onOpen(todoId)
        dismiss()
    }

    /// ✕, a pull down and a tap outside: with words typed this asks once, an empty sheet closes.
    private func requestClose() {
        if mode == .line, entry.holdsWords || !files.isEmpty {
            lowerKeyboard()
            asking = true
        } else {
            close(discarding: mode == .line)
        }
    }

    private func close(discarding: Bool) {
        if discarding {
            restored = false
            kept.discard(keptKey)
        }
        dismiss()
    }

    // MARK: - Plain words

    @ViewBuilder private var describeBlock: some View {
        if dictation?.ownsBox == true {
            // A live take rewrites the words continuously; the field has no caret to offer then.
            ScrollView {
                Text(plainWords.wrappedValue).font(.title3).frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 160)
            .defaultScrollAnchor(.bottom)
        } else {
            TodoPlainTextEditor(
                text: plainWords, isFocused: describeFocused, font: .preferredFont(forTextStyle: .title3),
                showsKeyboardBar: false
            )
            .frame(minHeight: 96, maxHeight: 180)
            .overlay(alignment: .topLeading) {
                if plainWords.wrappedValue.isEmpty {
                    Text("Say or write what needs doing")
                        .font(.title3)
                        .foregroundStyle(PaiPalette.Semantic.textFaint)
                        .padding(.top, 8)
                        .allowsHitTesting(false)
                }
            }
            .disabled(reading)
        }
        describeStatus
        HStack(spacing: 2) {
            Button(action: switchMode) {
                Label("Back to normal add", systemImage: "arrow.uturn.backward").font(.footnote.weight(.semibold))
            }
            .disabled(reading)
            .accessibilityIdentifier("todo-add-mode")
            Spacer()
            if TodoKeyboard.shared.isUp {
                TodoRailButton(
                    systemImage: "keyboard.chevron.compact.down", label: "Hide keyboard", action: lowerKeyboard)
            }
            TodoRailButton(systemImage: "arrow.up", label: "Send", prominent: true, disabled: !canSend, action: send)
        }
    }

    @ViewBuilder private var describeStatus: some View {
        HStack(spacing: 10) {
            if let dictation, let voice = environment.connection?.voice, let settings = environment.connection?.settings
            {
                VoiceRecorderButton(
                    controller: voice, isMine: dictation.micIsMine, canStartOverride: dictation.canStartOverride,
                    onStart: { sttMode in startDictation(dictation, sttMode) },
                    alternateMode: settings.alternateRecordingMode
                ) {
                    startDictation(dictation, settings.defaultRecordingMode)
                }
            }
            if reading {
                Text("Reading…").font(.footnote).foregroundStyle(.secondary)
            } else if dictation?.isRecordingHere == true, let voice = environment.connection?.voice {
                VoiceRecordingIndicator(controller: voice)
            }
            Spacer(minLength: 0)
        }
        if let failure {
            VStack(alignment: .leading, spacing: 6) {
                Text(failure.message)
                    .font(.footnote)
                    .foregroundStyle(PaiPalette.Semantic.errorText)
                HStack(spacing: 16) {
                    Button("Try again", action: send)
                    Button("Add as typed", action: addAsTyped)
                }
                .font(.footnote.weight(.semibold))
            }
        }
    }

    /// Switching keeps the words.
    private func switchMode() {
        let carried = words
        withAnimation(.easeOut(duration: 0.2)) { picker = nil }
        mode = mode == .line ? .describe : .line
        failure = nil
        if mode == .line { draft.text = carried } else { plainWords.wrappedValue = carried }
        titleFocused = mode == .line
        describeFocused = mode == .describe
    }

    private func startDictation(_ dictation: ComposerDictation, _ sttMode: VoiceSttMode) {
        Task { await dictation.toggle(sttMode: sttMode, preText: plainWords.wrappedValue) }
    }

    private func sendPlainWords() {
        guard canSend else { return }
        let text = VoiceRecordingResult.withoutSttMarkers(plainWords.wrappedValue)
        reading = true
        failure = nil
        // Unstructured, so the todos still arrive when the sheet is closed while the model reads.
        Task {
            do {
                let composed = try await todos.compose(text: text, place: place)
                drafts?.clearDraft(key: Self.describeKey)
                reading = false
                onComposed(composed)
                dismiss()
            } catch {
                reading = false
                failure = error as? TodosComposeFailure ?? .unreachable
            }
        }
    }

    /// The plain words as one todo, read by the parser like any line, so they are never lost.
    private func addAsTyped() {
        let text = VoiceRecordingResult.withoutSttMarkers(plainWords.wrappedValue)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let changeId = todos.capture(text: text, place: place, dismissed: dismissed)
        drafts?.clearDraft(key: Self.describeKey)
        failure = nil
        mode = .line
        titleFocused = true
        report(changeId, todoId: todos.createdTodoId(ofChange: changeId), words: text)
    }
}
