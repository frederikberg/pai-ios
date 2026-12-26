import PAIKit
import SwiftUI

/// The short chip after a model's name that says who pays for it (`INF`). Never alone for
/// VoiceOver: the row's spoken form carries the payer in words.
struct PayerChip: View {
    let tag: String

    var body: some View {
        Text(tag)
            .font(PaiTypography.captionEmphasized.font)
            .foregroundStyle(PaiPalette.Semantic.textMuted)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(PaiPalette.Semantic.raisedSurface, in: Capsule())
            .accessibilityHidden(true)
    }
}

/// A group's header: the server's label with its caption small beside it.
struct ModelGroupHeader: View {
    let label: String
    let caption: String?

    var body: some View {
        HStack(spacing: 6) {
            Text(label)
            if let caption {
                Text(caption)
                    .font(PaiTypography.caption.font)
                    .textCase(nil)
                    .foregroundStyle(PaiPalette.Semantic.textMuted)
            }
        }
    }
}

/// One tappable model row: its name, the payer's chip where the server sent one, a check, and the
/// preview note under it where the model is a preview. The spoken form says where it runs and who
/// pays, in the server's parts.
struct ModelChoiceRow: View {
    let title: String
    let tag: String?
    let previewNote: String?
    let spoken: String?
    let isSelected: Bool
    let isDisabled: Bool
    let identifier: String
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).foregroundStyle(PaiPalette.Semantic.textPrimary)
                    if let tag { PayerChip(tag: tag) }
                    Spacer()
                    if isSelected {
                        Image(systemName: "checkmark").foregroundStyle(PaiPalette.primary500)
                    }
                }
                if let previewNote {
                    Text(previewNote)
                        .font(PaiTypography.caption.font)
                        .foregroundStyle(PaiPalette.Semantic.textMuted)
                        .multilineTextAlignment(.leading)
                }
            }
        }
        .disabled(isDisabled)
        .accessibilityLabel(spoken ?? title)
        .accessibilityIdentifier(identifier)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

/// The picker's rows under the server's group headers, in the server's order; the Mistral group
/// says why where its plan models are not on offer. Shared by the New Session picker, a running
/// session's and the Start-with page, which differ only in what a tap does.
struct GroupedModelRows: View {
    let sections: [ModelPickerSection]
    let title: (SessionModelInfo) -> String
    let isSelected: (SessionModelInfo) -> Bool
    let isDisabled: (SessionModelInfo) -> Bool
    let identifier: (SessionModelInfo) -> String
    let onSelect: (SessionModelInfo) -> Void

    var body: some View {
        ForEach(sections) { section in
            ForEach(section.blocks) { block in
                Section {
                    if let sentence = block.sentence {
                        Text(sentence)
                            .font(PaiTypography.caption.font)
                            .foregroundStyle(PaiPalette.Semantic.warningText)
                            .accessibilityIdentifier("model-group-unavailable")
                    }
                    ForEach(block.models) { model in
                        row(model, groupLabel: block.groupLabel)
                    }
                } header: {
                    if let header = block.header {
                        ModelGroupHeader(label: header.label, caption: header.caption)
                    }
                }
            }
        }
    }

    private func row(_ model: SessionModelInfo, groupLabel: String?) -> some View {
        // A Claude row's name already carries its version and its group names the payer; every
        // other row says where it runs and who pays when it is read out.
        let spoken: String? = model.isOtherEngine || model.isPreview ? model.explanation(groupLabel: groupLabel) : nil
        return ModelChoiceRow(
            title: title(model), tag: model.payerTag, previewNote: model.isPreview ? model.previewNote : nil,
            spoken: spoken, isSelected: isSelected(model),
            isDisabled: isDisabled(model), identifier: identifier(model), onSelect: { onSelect(model) })
    }
}

/// The ultra-fast models laid out by who pays; no chips, since the header is the only difference
/// between two rows.
struct GroupedUltraFastRows: View {
    let sections: [UltraFastSection]
    let isSelected: (UltraFastModelInfo) -> Bool
    let isDisabled: Bool
    let identifier: (UltraFastModelInfo) -> String
    let onSelect: (UltraFastModelInfo) -> Void

    var body: some View {
        ForEach(sections) { section in
            Section {
                ForEach(section.models) { model in
                    ModelChoiceRow(
                        title: model.pickerLabel, tag: nil,
                        previewNote: model.preview == true ? model.previewNote : nil,
                        spoken: model.explanation, isSelected: isSelected(model), isDisabled: isDisabled,
                        identifier: identifier(model), onSelect: { onSelect(model) })
                }
            } header: {
                if let group = section.group { Text(group.label) }
            }
        }
    }
}

/// The line under a picker that says, for the chosen model, where it runs and who pays: what a hover
/// is on the web. Only for a model of another engine or a preview, whose name alone leaves it out.
struct ChosenModelExplanation: View {
    let entry: SessionModelInfo?
    let groups: [SessionModelGroup]?

    var body: some View {
        if let text {
            Text(text)
                .font(PaiTypography.caption.font)
                .foregroundStyle(PaiPalette.Semantic.textMuted)
                .accessibilityIdentifier("chosen-model-explanation")
        }
    }

    var text: String? {
        guard let entry, entry.isOtherEngine || entry.isPreview else { return nil }
        let groupLabel: String? = groups?.first { $0.engine == entry.engine }?.label
        return entry.explanation(groupLabel: groupLabel)
    }
}
