import PAIKit
import SwiftUI

/// Todos' Help page: the words are `TodoHelp`, this draws them. It needs no sign-in or network,
/// so a guest sees the same page as the owner.
struct TodoHelpScreen: View {
    var body: some View {
        List {
            ForEach(TodoHelp.topics) { topic in
                TodoHelpTopicSection(topic: topic)
            }
        }
        .navigationTitle("Help")
        .navigationBarTitleDisplayMode(.inline)
        .fixtureFact("todosHelpTopics", String(TodoHelp.topics.count))
    }
}

private struct TodoHelpTopicSection: View {
    let topic: TodoHelp.Topic

    var body: some View {
        Section {
            Text(topic.lead).font(.subheadline)
            ForEach(topic.entries) { entry in
                TodoHelpEntryRow(entry: entry, color: topic.color)
            }
            if !topic.subtaskModes.isEmpty {
                TodoHelpExampleTree(color: topic.color)
            }
            ForEach(topic.subtaskModes) { mode in
                TodoHelpSubtaskPicture(mode: mode, color: topic.color)
            }
            if let note = topic.note {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(PaiPalette.Semantic.textMuted)
            }
        } header: {
            HStack(spacing: 8) {
                Image(systemName: topic.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(RoundedRectangle(cornerRadius: 5).fill(topic.color.swatch))
                Text(topic.title)
            }
        }
    }
}

private struct TodoHelpEntryRow: View {
    let entry: TodoHelp.Entry
    let color: TodoColor

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let symbol = entry.symbol {
                Image(systemName: symbol)
                    .font(.system(size: 15))
                    .foregroundStyle(color.ink)
                    .frame(width: 24)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.term)
                    .font(entry.isCode ? .system(.subheadline, design: .monospaced) : .subheadline)
                    .fontWeight(entry.isCode ? .regular : .semibold)
                    .foregroundStyle(PaiPalette.Semantic.textStrong)
                Text(entry.text)
                    .font(.footnote)
                    .foregroundStyle(PaiPalette.Semantic.textMuted)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// A mode's name and sentence over a small picture of the list it makes of the example tree.
private struct TodoHelpSubtaskPicture: View {
    let mode: TodoHelp.SubtaskMode
    let color: TodoColor

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(mode.name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(PaiPalette.Semantic.textStrong)
            Text(mode.text)
                .font(.footnote)
                .foregroundStyle(PaiPalette.Semantic.textMuted)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(mode.rows) { row in
                    TodoHelpPictureRow(row: row, color: color)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(color.chip))
        }
        .padding(.vertical, 4)
    }
}

/// The list every Subtasks picture is made from; the row that does not match the search is dimmed.
private struct TodoHelpExampleTree: View {
    let color: TodoColor

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("The list that is searched")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(PaiPalette.Semantic.textStrong)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(TodoHelp.subtaskExample) { row in
                    TodoHelpPictureRow(row: row, color: color)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(color.chip))
            Text("Dimmed rows do not match the search.")
                .font(.caption)
                .foregroundStyle(PaiPalette.Semantic.textMuted)
        }
        .padding(.vertical, 4)
    }
}

private struct TodoHelpPictureRow: View {
    let row: TodoHelp.PictureRow
    let color: TodoColor

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "circle")
                .font(.system(size: 11))
                .foregroundStyle(row.matches ? color.ink : PaiPalette.Semantic.textMuted)
            Text(row.title)
                .font(.footnote)
                .foregroundStyle(row.matches ? PaiPalette.Semantic.textStrong : PaiPalette.Semantic.textMuted)
            if let parent = row.parent {
                Text("in \(parent)")
                    .font(.caption2)
                    .foregroundStyle(PaiPalette.Semantic.textMuted)
            }
        }
        .padding(.leading, CGFloat(row.depth) * 18)
        .accessibilityElement(children: .combine)
    }
}
