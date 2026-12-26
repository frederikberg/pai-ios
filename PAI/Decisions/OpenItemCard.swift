import PAIKit
import SwiftUI

/// One open item, a decision (`D7`) or a suggestion (`S7`), the same card wherever it is answered:
/// inside a reply, in the session's pin and in Open items. Its answers are the agent's options
/// (a suggestion's is Do it), Other…, Todo and Dismiss. A tap on an option stores the pick on the
/// server, visible on every device and editable until sent; Other… asks for own words in a sheet
/// (``OwnWordsSheet``) and stores them the same way. Nothing reaches a composer from here: Add to
/// message (``AddToMessageButton``) does that. Todo and Dismiss close the item with an Undo toast.
///
/// Its sections and words are ``InlineItemLayout``'s. Inside a reply (``init(inline:measured:)``)
/// each section is pinned to the height the transcript measured for its row and the context is
/// always shown; in a list (``init(item:onTransfer:)``) the card sizes itself, the title folds the
/// context, and `onTransfer` adds Move to… to a free item; inside a reply a free item always has
/// it, and the card presents the sheet itself.
struct OpenItemCard: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var contextShown = false
    @State private var transferring: OpenItem?

    let item: OpenItem
    private let onTransfer: ((OpenItem) -> Void)?
    /// Whether a free item shows Transfer: in a list when the host handles it, in a reply always.
    private let offersTransfer: Bool
    /// The draft state the transcript measured the card with; `nil` reads it from the draft.
    private let measuredDraftState: OpenItemDraftState?
    private let measured: InlineItemLayout.Measured?

    init(item: OpenItem, onTransfer: ((OpenItem) -> Void)? = nil) {
        self.item = item
        self.onTransfer = onTransfer
        self.offersTransfer = onTransfer != nil
        self.measuredDraftState = nil
        self.measured = nil
    }

    init(inline: InlineOpenItem, measured: InlineItemLayout.Measured) {
        self.item = inline.item
        self.onTransfer = nil
        self.offersTransfer = true
        self.measuredDraftState = inline.draftState
        self.measured = measured
    }

    private var store: OpenItemsStore? { environment.connection?.openItems }

    /// A guest with one single answer to give has nothing to mark first: the answer is the button
    /// and sends itself. The owner batches his answers with what he types.
    private var sendsOnTap: Bool { environment.capabilities.isGuest && item.singleAnswer != nil }

    private func send(_ answer: String) {
        guard let store else { return }
        let item = item
        let drafts = environment.connection?.drafts
        Task {
            guard await store.send(answer, for: item) else { return }
            if let key = item.owner.draftKey, let label = item.label, let drafts {
                drafts.setDraftText(key: key, text: AnswerLines.removing([label], from: drafts.draftText(for: key)))
            }
        }
    }

    private var draftState: OpenItemDraftState {
        if let measuredDraftState { return measuredDraftState }
        guard let key = item.owner.draftKey, let drafts = environment.connection?.drafts else { return .none }
        return OpenItemDraftState.of(item, draft: drafts.draftText(for: key))
    }

    /// Inside a reply exactly when the row measured room for it; in a list once the title is tapped.
    private var showsContext: Bool {
        if let measured { return measured.context > 0 }
        return contextShown && !item.context.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: InlineItemLayout.sectionSpacing) {
            section(measured?.head) { head }
            section(measured?.title) { title }
            if showsContext {
                section(measured?.context) { MarkdownContentView(blocks: InlineItemLayout.contextBlocks(item)) }
            }
            stateContent
        }
        .foregroundStyle(PaiPalette.Semantic.textPrimary)
        .padding(.horizontal, InlineItemLayout.cardHorizontalPadding)
        .padding(.vertical, InlineItemLayout.cardVerticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PaiPalette.Semantic.raisedSurface, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(borderColor))
        .frame(height: measured.map { CGFloat($0.height) }, alignment: .top)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("open-item-\(item.label ?? item.id)")
        .sheet(item: $transferring) { TransferSheet(subject: .item($0)) }
    }

    /// Pinned to `height` inside a reply; at its own size in a list.
    @ViewBuilder
    private func section(_ height: Double?, @ViewBuilder content: () -> some View) -> some View {
        if let height {
            content().frame(maxWidth: .infinity, alignment: .topLeading).frame(height: height, alignment: .top)
        } else {
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var borderColor: Color {
        draftState == .none ? PaiPalette.Semantic.borderDefault : DecisionTone.inMessage
    }

    private var head: some View {
        HStack(spacing: 6) {
            Text(InlineItemLayout.headLabel(item))
                .font(PaiTypography.captionEmphasized.font)
                .foregroundStyle(PaiPalette.Semantic.textMuted)
                .lineLimit(1)
            if item.blocks && item.state == .open { DecisionStateChip(text: "blocks", tone: .red) }
        }
    }

    @ViewBuilder private var title: some View {
        let text = MarkdownContentView(blocks: [InlineItemLayout.titleBlock(item)])
        if measured == nil && !item.context.isEmpty {
            Button {
                contextShown.toggle()
            } label: {
                text.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows what it is about")
        } else {
            text
        }
    }

    @ViewBuilder private var stateContent: some View {
        switch item.state {
        case .open:
            answerGrid
            if let status = InlineItemLayout.statusText(item, draftState: draftState) {
                section(measured?.status) { statusLine(status) }
            }
        case .dismissed, .todo: closedRow
        default: finalLine
        }
    }

    // MARK: Answers

    /// The answers in rows of ``InlineItemLayout/answerColumns``, every button in a row as tall as
    /// its tallest label.
    private var answerGrid: some View {
        let answers = InlineItemLayout.answers(item, offersTransfer: offersTransfer)
        let rows = InlineItemLayout.rows(answers)
        return VStack(spacing: InlineItemLayout.answerRowSpacing) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                answerRow(row, height: rowHeight(index))
            }
        }
        .disabled(store?.busy.contains(item.id) == true)
    }

    private func rowHeight(_ index: Int) -> Double? {
        guard let rows = measured?.answerRows else { return nil }
        return rows.indices.contains(index) ? rows[index] : 0
    }

    @ViewBuilder
    private func answerRow(_ row: [InlineItemLayout.Answer], height: Double?) -> some View {
        let buttons = HStack(spacing: InlineItemLayout.answerColumnSpacing) {
            ForEach(row, id: \.self) { (answer: InlineItemLayout.Answer) in answerButton(answer) }
            ForEach(row.count..<InlineItemLayout.answerColumns, id: \.self) { (_: Int) in
                Color.clear.frame(maxWidth: .infinity)
            }
        }
        if let height {
            buttons.frame(height: height)
        } else {
            buttons.fixedSize(horizontal: false, vertical: true)
        }
    }

    private func answerButton(_ answer: InlineItemLayout.Answer) -> some View {
        let look = AnswerLook(answer, of: item, sendsOnTap: sendsOnTap)
        return Button {
            act(answer)
        } label: {
            MarkdownContentView(blocks: [InlineItemLayout.paragraph(InlineItemLayout.label(of: answer, in: item))])
                .foregroundStyle(look.foreground)
                .padding(.horizontal, InlineItemLayout.answerHorizontalPadding)
                .padding(.vertical, InlineItemLayout.answerVerticalPadding)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(look.selected ? DecisionTone.inMessage : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(look.border, style: StrokeStyle(lineWidth: 1, dash: look.dashed ? [4] : []))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(look.selected ? .isSelected : [])
        .accessibilityIdentifier("open-item-\(item.label ?? item.id)-\(look.identifier)")
    }

    private func statusLine(_ text: String) -> some View {
        Text(text)
            .font(PaiTypography.caption.font)
            .lineLimit(1)
            .foregroundStyle(draftState == .none ? PaiPalette.Semantic.textMuted : PaiPalette.amber500)
    }

    // MARK: Closed, in a list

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

    /// How the item ended, as a sentence: "Answered: yes", "Moved to …".
    private var finalText: String {
        let phrase = InlineItemLayout.closedPhrase(item)
        return phrase.prefix(1).uppercased() + String(phrase.dropFirst())
    }

    // MARK: Actions

    private func act(_ answer: InlineItemLayout.Answer) {
        guard let store else { return }
        let item = item
        switch answer {
        case .option(let option):
            if sendsOnTap {
                send(option)
            } else {
                Task { await store.choose(option, for: item) }
            }
        case .ownWords:
            OwnWordsSheet.present(for: item, current: item.ownWords) { (words: String?) in
                Task { await store.pick(item, words) }
            }
        case .todo: close(.todo)
        case .dismiss: close(.dismissed)
        case .transfer:
            if let onTransfer { onTransfer(item) } else { transferring = item }
        }
    }

    /// Todo or Dismiss, then a toast with Undo.
    private func close(_ closing: OpenItemsStore.Closing) {
        guard let store, let toasts = environment.connection?.toasts else { return }
        let item = item
        Task {
            guard await store.close(item, as: closing) else { return }
            toasts.show(
                closing == .todo ? "Made a todo" : "Dismissed",
                action: ToastMessage.Action(label: "Undo") { Task { await store.reopen(item) } })
        }
    }
}

/// How one answer button looks: picked, Other… dashed, the actions that send nothing muted.
private struct AnswerLook {
    let selected: Bool
    let dashed: Bool
    let muted: Bool
    let identifier: String

    init(_ answer: InlineItemLayout.Answer, of item: OpenItem, sendsOnTap: Bool) {
        switch answer {
        case .option(let option):
            // The one that sends itself is drawn as a button to press, not as a choice.
            selected = sendsOnTap || item.isPicked(option)
            dashed = false
            muted = false
            identifier = "option-\(option)"
        case .ownWords:
            selected = item.ownWords != nil
            dashed = true
            muted = false
            identifier = "own-words"
        case .todo:
            selected = false
            dashed = false
            muted = false
            identifier = "todo"
        case .dismiss, .transfer:
            selected = false
            dashed = false
            muted = true
            identifier = answer == .dismiss ? "dismiss" : "transfer"
        }
    }

    var foreground: Color {
        if selected { return .white }
        return muted ? PaiPalette.Semantic.textSecondary : PaiPalette.Semantic.textPrimary
    }

    var border: Color {
        if selected { return DecisionTone.inMessage }
        return muted ? PaiPalette.Semantic.borderDefault : PaiPalette.Semantic.borderStrong
    }
}
