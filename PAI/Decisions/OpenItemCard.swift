import PAIKit
import SwiftUI

/// One open item, a decision (`D7`) or a suggestion (`S7`), the same card for both: the agent's
/// options (a suggestion's is Do it), Other…, Todo and Dismiss. A tap on an option stores the pick
/// on the server, visible on every device and editable until sent; Other… stores what is typed
/// after 0.7 s of rest and when the field loses focus. Nothing reaches a composer from here:
/// Add to message (``AddToMessageButton``) does that. Todo and Dismiss close the item and leave
/// the card in place with an Undo until the list it stands in is left.
///
/// `onTransfer` shows a Transfer button on a free item, which can move alone; a report's items
/// move with the report.
struct OpenItemCard: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var contextShown = false
    @State private var writingOther = false
    @State private var otherText = ""
    @State private var pendingSave: Task<Void, Never>?
    @FocusState private var otherFocused: Bool

    let item: OpenItem
    var onTransfer: ((OpenItem) -> Void)?

    private var store: OpenItemsStore? { environment.connection?.openItems }

    /// The words the reader typed as the answer, when the pick is none of the offered options.
    private var ownWords: String? {
        guard let pick = item.pick, !item.options.contains(pick) else { return nil }
        return pick
    }

    private var otherChosen: Bool { writingOther || ownWords != nil }

    private var draftState: OpenItemDraftState {
        guard let key = item.owner.draftKey, let drafts = environment.connection?.drafts else { return .none }
        return OpenItemDraftState.of(item, draft: drafts.draftText(for: key))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            head
            titleRow
            if contextShown && !item.context.isEmpty {
                MarkdownContentView(blocks: MarkdownParser.parse(item.context))
            }
            stateContent
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PaiPalette.Semantic.raisedSurface, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(borderColor))
        .onAppear { otherText = ownWords ?? "" }
        .onChange(of: item.pick) {
            if !otherFocused { otherText = ownWords ?? "" }
        }
        .accessibilityIdentifier("open-item-\(item.label ?? item.id)")
    }

    private var borderColor: Color {
        draftState == .none ? PaiPalette.Semantic.borderDefault : DecisionTone.inMessage
    }

    private var head: some View {
        HStack(spacing: 6) {
            Text(headLabel)
                .font(PaiTypography.captionEmphasized.font)
                .foregroundStyle(PaiPalette.Semantic.textMuted)
            if item.blocks && item.state == .open { DecisionStateChip(text: "blocks", tone: .red) }
        }
    }

    private var headLabel: String {
        let kind = item.kind == .act ? "SUGGESTION" : "DECISION"
        guard let label = item.label else { return kind }
        return "\(kind) · \(label)"
    }

    private var titleRow: some View {
        Button {
            contextShown.toggle()
        } label: {
            Text(item.title)
                .font(PaiTypography.bodyEmphasized.font)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .accessibilityHint(item.context.isEmpty ? "" : "Shows what it is about")
    }

    @ViewBuilder private var stateContent: some View {
        switch item.state {
        case .open: openControls
        case .dismissed, .todo: closedRow
        default: finalLine
        }
    }

    // MARK: Open

    private var openControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            NoteInlineFlowLayout {
                ForEach(item.options, id: \.self) { option in
                    DecisionOptionButton(label: optionLabel(option), selected: item.pick == option) {
                        choose(option)
                    }
                }
                DecisionOptionButton(label: "Other…", selected: otherChosen, dashed: true) { toggleOther() }
                DecisionOptionButton(label: "Todo", selected: false) { close(.todo) }
                DecisionOptionButton(label: "Dismiss", selected: false, muted: true) { close(.dismissed) }
                if let onTransfer, item.report == nil {
                    DecisionOptionButton(label: "⇄ Transfer", selected: false, muted: true) { onTransfer(item) }
                }
            }
            .disabled(store?.busy.contains(item.id) == true)
            if otherChosen { otherField }
            statusLine
        }
    }

    private func optionLabel(_ option: String) -> String {
        item.kind == .decision && item.isRecommended(option) ? option + " (recommended)" : option
    }

    private var otherField: some View {
        TextField("Your answer to \(item.label ?? "this")", text: $otherText, axis: .vertical)
            .lineLimit(1...4)
            .textFieldStyle(.roundedBorder)
            .focused($otherFocused)
            .onChange(of: otherText) { scheduleSave() }
            .onChange(of: otherFocused) { _, focused in
                if !focused { saveNow() }
            }
            .accessibilityIdentifier("open-item-own-words")
    }

    @ViewBuilder private var statusLine: some View {
        switch draftState {
        case .inMessage:
            Text("In your message").font(PaiTypography.caption.font).foregroundStyle(PaiPalette.amber500)
        case .changed(let line):
            Text("Changed since added: your message says “\(line)”")
                .font(PaiTypography.caption.font)
                .foregroundStyle(PaiPalette.amber500)
        case .none:
            if let pick = item.pick {
                Text("Picked: \(pick) · not in your message yet")
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.Semantic.textMuted)
            }
        }
    }

    // MARK: Closed

    private var closedRow: some View {
        HStack {
            Text(item.state == .todo ? "Made a todo" : "Dismissed")
                .font(PaiTypography.caption.font)
                .foregroundStyle(PaiPalette.Semantic.textMuted)
            Button("Undo") { Task { await store?.reopen(item) } }
                .font(PaiTypography.captionEmphasized.font)
                .accessibilityIdentifier("open-item-undo")
        }
    }

    private var finalLine: some View {
        Text(finalText)
            .font(PaiTypography.caption.font)
            .foregroundStyle(item.state == .answered ? DecisionTone.answered : PaiPalette.Semantic.textMuted)
    }

    private var finalText: String {
        switch item.state {
        case .answered: item.answer.map { "Answered: \($0)" } ?? "Answered"
        case .withdrawn: "Withdrawn by the agent"
        case .moved: "Moved to \(item.movedTo?.sessionTitle ?? "another owner")"
        case .expired: "Expired"
        default: ""
        }
    }

    // MARK: Actions

    private func choose(_ option: String) {
        pendingSave?.cancel()
        writingOther = false
        otherText = ""
        Task { await store?.choose(option, for: item) }
    }

    private func toggleOther() {
        if otherChosen {
            pendingSave?.cancel()
            writingOther = false
            otherText = ""
            if ownWords != nil { Task { await store?.pick(item, nil) } }
            return
        }
        writingOther = true
        otherFocused = true
    }

    private func close(_ closing: OpenItemsStore.Closing) {
        Task { await store?.close(item, as: closing) }
    }

    private func scheduleSave() {
        pendingSave?.cancel()
        let text = otherText
        pendingSave = Task {
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            await store?.pick(item, text)
        }
    }

    private func saveNow() {
        pendingSave?.cancel()
        guard otherText != (item.pick ?? "") else { return }
        let text = otherText
        Task { await store?.pick(item, text) }
    }
}
