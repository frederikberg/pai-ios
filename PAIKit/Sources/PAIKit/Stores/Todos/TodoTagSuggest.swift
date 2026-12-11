import Foundation

/// The tags offered while a tag is typed on the add line: which word the caret is in, which of
/// the person's tags it can mean, in what order, and the edit a tap makes. `#` and `@` both start
/// a tag (the server's capture parser reads them alike).
public enum TodoTagSuggest {
    /// A word starting with `#` or `@` with the caret in it. Offsets are UTF-16, as the text
    /// view counts. `prefix` is what stands between the marker and the caret; `end` is where the
    /// word stops, which is past the caret when the caret sits inside it.
    public struct Word: Equatable, Sendable {
        public let sigil: String
        public let prefix: String
        public let start: Int
        public let end: Int
    }

    /// The web's `tagWordAt` (`quickadd/line.ts`): the marker must start the line or follow
    /// whitespace, and nothing between it and the caret may be whitespace, `#` or `@`. Nil
    /// anywhere else.
    public static func word(in text: String, caret: Int) -> Word? {
        let units = Array(text.utf16)
        guard caret >= 0, caret <= units.count else { return nil }
        let before = String(decoding: units[..<caret], as: UTF16.self)
        let tail = before.reversed().prefix { !breaks($0) }
        let prefix = String(tail.reversed())
        let head = before.dropLast(tail.count)
        guard let sigil = head.last, sigil == "#" || sigil == "@" else { return nil }
        if let previous = head.dropLast().last, !previous.isWhitespace { return nil }
        let after = String(decoding: units[caret...], as: UTF16.self)
        let rest = after.prefix { !breaks($0) }
        return Word(
            sigil: String(sigil), prefix: prefix, start: caret - prefix.utf16.count - 1,
            end: caret + String(rest).utf16.count)
    }

    private static func breaks(_ character: Character) -> Bool {
        character.isWhitespace || character == "#" || character == "@"
    }

    /// The caret a text view's state offers suggestions for: none for a selection, nor while the
    /// keyboard holds marked text (a composition, a dictation hypothesis).
    public static func caret(selection: NSRange, hasMarkedText: Bool) -> Int? {
        selection.length == 0 && !hasMarkedText ? selection.location : nil
    }

    /// A tag as the line can offer it: its stored spelling and how many open todos carry it.
    public struct Known: Equatable, Sendable {
        public let name: String
        public let count: Int
    }

    /// The tags known where the todo goes: those of its list, every list's while it has none.
    /// Names are merged case-insensitively with their counts summed; `adding` puts names in that
    /// are not tags yet (a todo's own) with no count. Most used first, then by name.
    public static func known(_ tags: [TodoTag], listId: String?, adding extra: [String] = []) -> [Known] {
        var merged: [String: Known] = [:]
        for tag in tags where listId == nil || tag.listId == listId {
            let key = tag.name.lowercased()
            merged[key] = Known(name: merged[key]?.name ?? tag.name, count: (merged[key]?.count ?? 0) + tag.openCount)
        }
        for name in extra where merged[name.lowercased()] == nil {
            merged[name.lowercased()] = Known(name: name, count: 0)
        }
        return merged.values.sorted { first, second in
            if first.count != second.count { return first.count > second.count }
            return first.name.lowercased() < second.name.lowercased()
        }
    }

    /// One entry of the row: a tag that exists, the one typed in full, or the tag the word
    /// would make.
    public struct Item: Equatable, Sendable, Identifiable {
        public enum Kind: Equatable, Sendable { case existing, exact, new }
        public let name: String
        public let kind: Kind

        public var id: String { (kind == .new ? "new:" : "tag:") + name.lowercased() }
    }

    /// The server's capture parser drops these from a tag's end (`_TAG_TRAILING`).
    static let trailing: Set<Character> = [".", ",", ";", ":", "!", "?", ")"]

    /// The name the parser reads from what is typed after the marker; nil where it reads no tag
    /// (nothing left once the trailing punctuation goes, or only digits).
    public static func tagName(typed: String) -> String? {
        var name = Substring(typed)
        while let last = name.last, trailing.contains(last) { name = name.dropLast() }
        guard !name.isEmpty, !name.allSatisfy(\.isNumber) else { return nil }
        return String(name)
    }

    /// The row for a word: with nothing typed the most used tags; otherwise the tag typed in full
    /// first, then names starting with it, then names with a part after a `/` starting with it,
    /// then names containing it, each group most used first. A name no tag has comes last as the
    /// tag it would make. Tags in `onTodo` are left out: the todo has them already.
    public static func items(for word: Word, known: [Known], onTodo: [String], limit: Int = 20) -> [Item] {
        let taken = Set(onTodo.map { $0.lowercased() })
        let open = known.filter { !taken.contains($0.name.lowercased()) }
        guard !word.prefix.isEmpty else { return open.prefix(limit).map { Item(name: $0.name, kind: .existing) } }
        let typed = (tagName(typed: word.prefix) ?? word.prefix).lowercased()
        var groups: [[Known]] = [[], [], [], []]
        for tag in open {
            let name = tag.name.lowercased()
            if name == typed {
                groups[0].append(tag)
            } else if name.hasPrefix(typed) {
                groups[1].append(tag)
            } else if name.split(separator: "/").dropFirst().contains(where: { $0.hasPrefix(typed) }) {
                groups[2].append(tag)
            } else if name.contains(typed) {
                groups[3].append(tag)
            }
        }
        var items = groups[0].map { Item(name: $0.name, kind: .exact) }
        items += groups.dropFirst().joined().map { Item(name: $0.name, kind: .existing) }
        items = Array(items.prefix(limit))
        let exists = known.contains { $0.name.lowercased() == typed }
        if !exists, let name = tagName(typed: word.prefix) { items.append(Item(name: name, kind: .new)) }
        return items
    }

    /// Whether a tag on the todo is one the person does not have yet: the server makes it when
    /// the todo is sent.
    public static func isNew(_ name: String, known: [Known]) -> Bool {
        !known.contains { $0.name.lowercased() == name.lowercased() }
    }

    /// The tags typed as words of the line, leaving out the word the caret is in: what the parser
    /// will read from them once that word is finished.
    public static func typedTags(in text: String, except word: Word?) -> [String] {
        var tags: [String] = []
        var piece = ""
        var start = 0
        var offset = 0
        func finish() {
            defer { piece = "" }
            guard start != word?.start, let first = piece.first, first == "#" || first == "@" else { return }
            let rest = piece.dropFirst()
            guard !rest.contains(where: breaks), let name = tagName(typed: String(rest)) else { return }
            tags.append(name)
        }
        for character in text {
            if character.isWhitespace {
                finish()
            } else {
                if piece.isEmpty { start = offset }
                piece.append(character)
            }
            offset += character.utf16.count
        }
        finish()
        return tags
    }

    /// The edit a tap on `name` makes: the whole word, marker to its end, becomes the marker
    /// typed and the tag's stored spelling, with one space after it unless one follows already.
    /// The caret lands after that space.
    public static func insertion(of name: String, for word: Word, in text: String) -> SkillComposer.Insertion {
        let units = Array(text.utf16)
        let end = min(word.end, units.count)
        let next = end < units.count ? String(decoding: units[end..<(end + 1)], as: UTF16.self) : ""
        let spaced = next.first?.isWhitespace == true
        let replacement = word.sigil + name + (spaced ? "" : " ")
        return SkillComposer.Insertion(
            range: NSRange(location: word.start, length: end - word.start), replacement: replacement,
            caret: word.start + replacement.utf16.count + (spaced ? 1 : 0))
    }

    /// The edit that types a tag marker at the caret: a space before it when it would join the
    /// word before, and one after it when it would join the word after. The caret lands right
    /// after the marker.
    public static func marker(in text: String, caret: Int) -> SkillComposer.Insertion {
        let units = Array(text.utf16)
        let at = max(0, min(caret, units.count))
        let before = String(decoding: units[..<at], as: UTF16.self).last
        let after = String(decoding: units[at...], as: UTF16.self).first
        let lead = before.map { $0.isWhitespace ? "" : " " } ?? ""
        let trail = after.map { $0.isWhitespace ? "" : " " } ?? ""
        return SkillComposer.Insertion(
            range: NSRange(location: at, length: 0), replacement: lead + "#" + trail, caret: at + lead.utf16.count + 1)
    }
}
