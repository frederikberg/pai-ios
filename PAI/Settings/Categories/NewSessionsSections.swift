import PAIKit
import SwiftUI

/// The model a person's new sessions start with, and its thinking level: the same grouped choice the
/// New Session screen offers, with Default leaving the choice to the instance. A choice that cannot
/// start right now (signed out, the guests' Mistral share used up) is kept; the New Session screen
/// says it starts on Default meanwhile.
struct NewSessionsSections: View {
    let settings: SettingsStore
    private var registry: SettingsRegistryStore { settings.registry }
    private var catalog: SessionModelCatalog { settings.modelCatalog.catalog }

    private var startEntry: SessionModelInfo? { catalog.entry(registry.startModel) }

    var body: some View {
        RegistryPlaceholder(store: registry)
        if registry.isLoaded {
            if registry.hasStartModel {
                startWith
                thinking
                keptNote
            } else {
                Section {
                    Text("This server does not keep a start model yet.")
                        .font(PaiTypography.caption.font)
                        .foregroundStyle(PaiPalette.Semantic.textMuted)
                }
            }
        }
    }

    @ViewBuilder
    private var startWith: some View {
        Section {
            ModelChoiceRow(
                title: defaultTitle, tag: nil, previewNote: nil, spoken: nil, isSelected: registry.startModel == nil,
                isDisabled: false, identifier: "start-model-default",
                onSelect: { Task { await registry.setStart(model: nil, thinking: nil) } })
        } header: {
            Text("Start with · \(SettingsScope.synced.label)")
        } footer: {
            Text(
                "New sessions open on this choice. The New Session screen still lets you pick another for a single session."
            )
        }
        GroupedModelRows(
            sections: settings.modelCatalog.startSections,
            title: { (model: SessionModelInfo) in model.pickerLabel ?? model.id },
            isSelected: { (model: SessionModelInfo) in registry.startModel == model.id },
            isDisabled: { (model: SessionModelInfo) in !catalog.isOffered(model) },
            identifier: { (model: SessionModelInfo) in "start-model-\(model.id)" },
            onSelect: { (model: SessionModelInfo) in
                Task { await registry.setStart(model: model.id, thinking: nil) }
            })
    }

    /// The Default row reads as the instance's own start, with its version once the server names one.
    private var defaultTitle: String {
        catalog.defaultVersionLabel.map { "Default · " + $0 } ?? "Default"
    }

    @ViewBuilder
    private var thinking: some View {
        if let entry = startEntry, !entry.effortLevels.isEmpty {
            Section("Thinking") {
                thinkingRow(id: nil, label: "Default", entry: entry)
                ForEach(entry.effortLevels, id: \.self) { level in
                    thinkingRow(id: level, label: CreateSessionStore.effortLevelLabels[level] ?? level, entry: entry)
                }
            }
        }
    }

    private func thinkingRow(id: String?, label: String, entry: SessionModelInfo) -> some View {
        ModelChoiceRow(
            title: label, tag: nil, previewNote: nil, spoken: nil, isSelected: registry.startThinking == id,
            isDisabled: false, identifier: "start-thinking-\(id ?? "default")",
            onSelect: { Task { await registry.setStart(model: entry.id, thinking: id) } })
    }

    /// A start model the catalogue no longer lists: kept, and the screen says it starts on Default.
    @ViewBuilder
    private var keptNote: some View {
        if registry.startModel != nil, startEntry == nil, settings.modelCatalog.hasLoaded {
            Section {
                Text("That model is not on offer right now. New sessions start on Default until it is.")
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.Semantic.warningText)
            }
        }
    }
}
