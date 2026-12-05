import PAIKit
import SwiftUI

/// What an open item place inside a reply asks the transcript to do. Opening a closed item changes
/// the height of its row, so it goes through the controller, which re-measures and anchors.
struct InlineItemActions {
    /// Open a closed item's whole card again, or close it back to its line, by item id.
    let toggleReopened: @MainActor (String) -> Void
}

/// One open item where a reply embeds it, by `{{D<n>}}`, `{{S<n>}}` or a decision block: while
/// open, ``OpenItemCard`` (the card the pin and Open items draw, storing picks on the server);
/// once closed, one line with how it ended, which a tap opens to the read-only card and closes
/// again; for a number the session never had, the marker text. Swift port of the web's
/// `InlineDecision.tsx`.
///
/// Every section is pinned to the height ``InlineItemLayout`` measured for it, and every text is
/// drawn by the transcript's own markdown view, which the measurer mirrors, so the place is exactly
/// as tall as the row reserved for it.
struct InlineItemView: View {
    let openItem: MeasuredOpenItem
    let actions: InlineItemActions?

    private var measured: InlineItemLayout.Measured { openItem.measured }

    var body: some View {
        Group {
            switch openItem.display {
            case .loading:
                EmptyView()
            case .marker(let text):
                MarkdownContentView(blocks: [InlineItemLayout.paragraph(text)])
                    .frame(maxWidth: .infinity, alignment: .leading)
            case .blockText(let title, let body):
                blockText(title: title, body: body)
            case .open(let open):
                OpenItemCard(inline: open, measured: measured)
            case .closed(let item):
                closedLine(item)
            case .reopened(let item):
                ReopenedItemCard(item: item, measured: measured, actions: actions)
            }
        }
        .frame(height: measured.height, alignment: .top)
    }

    /// A decision block as written, in a plain frame with no answers.
    private func blockText(title: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: InlineItemLayout.sectionSpacing) {
            if measured.title > 0 {
                pinned(measured.title) { MarkdownContentView(blocks: [InlineItemLayout.blockTitleBlock(title)]) }
            }
            if measured.context > 0 {
                pinned(measured.context) { MarkdownContentView(blocks: InlineItemLayout.blockBodyBlocks(body)) }
            }
        }
        .padding(.horizontal, InlineItemLayout.cardHorizontalPadding)
        .padding(.vertical, InlineItemLayout.cardVerticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(PaiPalette.Semantic.borderDefault))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("inline-item-block")
    }

    private func closedLine(_ item: OpenItem) -> some View {
        Button {
            actions?.toggleReopened(item.id)
        } label: {
            MarkdownContentView(blocks: [InlineItemLayout.closedBlock(item)])
                .foregroundStyle(PaiPalette.Semantic.textSecondary)
                .padding(.horizontal, InlineItemLayout.cardHorizontalPadding)
                .padding(.vertical, InlineItemLayout.closedVerticalPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(
                            item.state == .answered ? DecisionTone.answered : PaiPalette.Semantic.borderDefault)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows the whole item")
        .accessibilityIdentifier("inline-item-\(item.label ?? item.id)")
    }
}

/// A section pinned to the height measured for it.
private func pinned(_ height: Double, @ViewBuilder content: () -> some View) -> some View {
    content().frame(maxWidth: .infinity, alignment: .topLeading).frame(height: height, alignment: .top)
}

/// A closed item opened again: its line, which closes it, then what the open card said —
/// recommendation, context, the options with the answered one marked — with nothing to press.
private struct ReopenedItemCard: View {
    let item: OpenItem
    let measured: InlineItemLayout.Measured
    let actions: InlineItemActions?

    var body: some View {
        VStack(alignment: .leading, spacing: InlineItemLayout.sectionSpacing) {
            pinned(measured.title) {
                Button {
                    actions?.toggleReopened(item.id)
                } label: {
                    MarkdownContentView(blocks: [InlineItemLayout.closedBlock(item)])
                        .foregroundStyle(PaiPalette.Semantic.textSecondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Shows only how it ended")
            }
            if measured.recommendation > 0, let recommendation = InlineItemLayout.recommendationBlock(item) {
                pinned(measured.recommendation) {
                    MarkdownContentView(blocks: [recommendation]).foregroundStyle(PaiPalette.Semantic.accentText)
                }
            }
            if measured.context > 0 {
                pinned(measured.context) { MarkdownContentView(blocks: InlineItemLayout.contextBlocks(item)) }
            }
            // Left out when there are no options, as the measurement leaves out its gap.
            if !measured.answerRows.isEmpty { optionGrid }
        }
        .foregroundStyle(PaiPalette.Semantic.textPrimary)
        .padding(.horizontal, InlineItemLayout.cardHorizontalPadding)
        .padding(.vertical, InlineItemLayout.closedVerticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(PaiPalette.Semantic.borderDefault))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("inline-item-\(item.label ?? item.id)")
    }

    /// The options in the open card's grid, each row pinned to its measured height.
    private var optionGrid: some View {
        let rows = InlineItemLayout.rows(item.options.map(InlineItemLayout.Answer.option))
        return VStack(spacing: InlineItemLayout.answerRowSpacing) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                HStack(spacing: InlineItemLayout.answerColumnSpacing) {
                    ForEach(row, id: \.self) { (answer: InlineItemLayout.Answer) in option(answer) }
                    ForEach(row.count..<InlineItemLayout.answerColumns, id: \.self) { (_: Int) in
                        Color.clear.frame(maxWidth: .infinity)
                    }
                }
                .frame(height: measured.answerRows.indices.contains(index) ? measured.answerRows[index] : 0)
            }
        }
    }

    private func option(_ answer: InlineItemLayout.Answer) -> some View {
        let chosen: Bool
        if case .option(let text) = answer, item.state == .answered, item.answer == text {
            chosen = true
        } else {
            chosen = false
        }
        let border: Color = chosen ? PaiPalette.primary500 : PaiPalette.Semantic.borderDefault
        return MarkdownContentView(blocks: [InlineItemLayout.paragraph(InlineItemLayout.label(of: answer, in: item))])
            .foregroundStyle(chosen ? PaiPalette.Semantic.textPrimary : PaiPalette.Semantic.textSecondary)
            .padding(.horizontal, InlineItemLayout.answerHorizontalPadding)
            .padding(.vertical, InlineItemLayout.answerVerticalPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(border, lineWidth: chosen ? 2 : 1))
            .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
