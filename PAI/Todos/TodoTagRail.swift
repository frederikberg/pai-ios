import PAIKit
import SwiftUI

/// The row above the keyboard while a tag is typed on the add line: it takes the field icons'
/// place at their height (`TodoRailFace.height`), so nothing above or below it moves. The filled
/// # on the left gives the icons back; the tags scroll sideways and a tap writes one into the
/// line. `trailing` is what the screen keeps on the right (keyboard down, send).
struct TodoTagRail<Trailing: View>: View {
    let word: TodoTagSuggest.Word
    let items: [TodoTagSuggest.Item]
    let tagColor: (String) -> TodoColor
    let onPick: (TodoTagSuggest.Item) -> Void
    let onClose: () -> Void
    let onTagPicker: () -> Void
    @ViewBuilder var trailing: () -> Trailing

    private static var start: String { "start" }

    var body: some View {
        HStack(alignment: .top, spacing: 2) {
            close
            chips
            trailing()
        }
        .frame(height: TodoRailFace.height, alignment: .top)
    }

    private var close: some View {
        Button(action: onClose) {
            TodoRailFaceView(systemImage: "number", word: TodoPicker.tags.railWord, active: true, set: false)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Back to the field icons")
        .contextMenu {
            Button("Choose from your tags", systemImage: "number", action: onTagPicker)
        }
    }

    private var chips: some View {
        ScrollViewReader { (proxy: ScrollViewProxy) in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(items) { (item: TodoTagSuggest.Item) in
                        chip(item)
                    }
                }
                .padding(.leading, 4)
                .padding(.trailing, Self.fadeWidth)
                .id(Self.start)
            }
            .mask(fade)
            .frame(height: TodoRailFace.iconHeight)
            .onChange(of: word.prefix) { (_: String, _: String) in
                proxy.scrollTo(Self.start, anchor: .leading)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tag suggestions")
    }

    private static var fadeWidth: CGFloat { 20 }

    /// The right edge fades where more chips follow; the row's trailing padding keeps the last
    /// chip clear of it.
    private var fade: some View {
        HStack(spacing: 0) {
            Rectangle()
            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: Self.fadeWidth)
        }
    }

    private func chip(_ item: TodoTagSuggest.Item) -> some View {
        Button {
            onPick(item)
        } label: {
            TodoTagSuggestChip(item: item, sigil: word.sigil, color: tagColor(item.name))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.name)
        .accessibilityValue(Self.spoken(item.kind))
        .accessibilityHint("Writes the tag into the line")
    }

    private static func spoken(_ kind: TodoTagSuggest.Item.Kind) -> String {
        switch kind {
        case .existing: "your tag"
        case .exact: "typed in full"
        case .new: "new tag"
        }
    }
}

/// One entry of the tag row: an existing tag in its own colours with its parent path dimmed, the
/// tag typed in full with a tick and a ring, or the tag the word would make, outlined with a plus.
struct TodoTagSuggestChip: View {
    let item: TodoTagSuggest.Item
    let sigil: String
    let color: TodoColor

    private var isNew: Bool { item.kind == .new }

    /// The marker and the parent path (`#pai/`), drawn dimmer than the leaf.
    private var head: String {
        let leaf = TodoIdentity.tagLeaf(item.name)
        return sigil + String(item.name.dropLast(leaf.count))
    }

    private var ink: Color { isNew ? PaiPalette.Semantic.textPrimary : color.chipText }

    private var fill: Color { isNew ? Color.clear : color.chip }

    private var ring: Color {
        switch item.kind {
        case .existing: .clear
        case .exact: color.swatch
        case .new: PaiPalette.Semantic.borderDefault
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            if isNew {
                Image(systemName: "plus").font(.caption.weight(.bold))
                Text("New tag")
            } else if item.kind == .exact {
                Image(systemName: "checkmark").font(.caption2.weight(.bold))
            }
            HStack(spacing: 0) {
                Text(head).foregroundStyle(isNew ? ink : ink.opacity(0.6))
                Text(TodoIdentity.tagLeaf(item.name))
            }
            .fontWeight(.semibold)
        }
        .font(.footnote.weight(.medium))
        .lineLimit(1)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .foregroundStyle(ink)
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background(Capsule().fill(fill))
        .overlay(Capsule().strokeBorder(ring, lineWidth: item.kind == .exact ? 1.5 : 1))
        .frame(height: TodoRailFace.iconHeight)
        .contentShape(Rectangle())
    }
}
