import Foundation

/// Which shape a transcript row renders as, and the pieces of that decision `Message` does not
/// already carry on its own — the trailing attachment paths a plain user message hides inside its
/// text, and a legacy row's content once its wrapper has been peeled off.
///
/// Ported from `MessageBubble.tsx`'s branch order (`messageDisplay.ts` in the web owns the
/// per-shape rendering data this pairs with — `MessageDisplay` in this package mirrors that half).
/// Order matters: several branches are only reachable because an earlier one did not match, so
/// this is one function over the full order rather than several independent predicates a caller
/// could run out of sequence.
public enum MessageRouting {

    public enum Route: Equatable, Sendable {
        /// `type == "system"`.
        case system
        /// `type == "tool_result"` with a result payload — a result is never paired with the
        /// call that produced it; see the type's doc comment.
        case toolResult
        /// A legacy `<local-command-…>` wrapper of kind `caveat`, or with an empty inner body —
        /// renders nothing.
        case hidden
        /// A legacy `<local-command-…>` wrapper carrying real stdout, from a window before the
        /// parser classified that tag — a permanent shape; nothing re-parses an ingested row.
        case legacyCommandOutput(content: String)
        /// An ordinary message the user (or a device on their behalf) typed, with any trailing VM
        /// attachment paths already split out of the displayed text.
        case user(text: String, attachmentPaths: [String])
        case agentMessage
        /// A genuine prompt relayed here from another session by the backend
        /// (`subtype: "pai_message"`). It reads like a typed message rather than framework
        /// plumbing, because that is what it is — someone said it, just not into this session.
        /// Falling through to a system card would file a real instruction under machinery.
        case relayedUser
        /// The second copy of a prompt the user sent, resent after an interrupt cut off the first
        /// (`subtype: "resent"`). Both copies are real; neither is redundant — it renders as the user's
        /// own bubble, visually subdued, with a small affordance saying why it is there, never as
        /// system chrome captioned with their own words. Carries pre-extracted attachment paths,
        /// same as ``user(text:attachmentPaths:)``.
        case resentUser(text: String, attachmentPaths: [String])
        /// A slash command or skill invocation, already in the clean `"{name}\n\n{args}"` shape.
        /// Files attached to the message ride at the end of the arguments, so `args` arrives with
        /// that trailing block already split into `attachmentPaths`, the same as a plain user
        /// message.
        case command(name: String, args: String, attachmentPaths: [String])
        /// Any other `type == "user"` subtype, and a `command` row whose content is still the
        /// raw, unparsed `<command-name>` XML wrapper — both permanent shapes for rows ingested
        /// before the classifier that would have caught them, degrading to a plain system card
        /// rather than misreading the wrapper as the card's label.
        case systemFallback(subtype: String?, content: String?)
        case assistant
        /// A shape this build does not recognise — a message type this client predates, or a
        /// `tool_result` row with no result payload. Renders nothing, the same as the original's
        /// final unmatched branch.
        case none
    }

    public static func route(for message: Message) -> Route {
        switch message.type {
        case .system:
            return .system

        case .toolResult:
            return message.toolResult != nil ? .toolResult : .none

        case .user where message.subtype == nil:
            let content = message.content ?? ""
            if let legacy = MessageDisplay.legacyLocalCommandTag(content) {
                return legacy.kind == "caveat" || legacy.inner.isEmpty
                    ? .hidden
                    : .legacyCommandOutput(content: legacy.inner)
            }
            let extracted = extractAttachmentPaths(content)
            return .user(text: extracted.text, attachmentPaths: extracted.paths)

        case .user where message.subtype == "agent_message":
            return .agentMessage

        case .user where message.subtype == "pai_message":
            return .relayedUser

        case .user where message.subtype == "resent":
            let extracted = extractAttachmentPaths(message.content ?? "")
            return .resentUser(text: extracted.text, attachmentPaths: extracted.paths)

        case .user where message.subtype == "command":
            let content = message.content ?? ""
            if MessageDisplay.isUnparsedCommandXml(content) {
                return .systemFallback(subtype: message.subtype, content: message.content)
            }
            let parts = MessageDisplay.commandParts(content)
            let extracted = extractAttachmentPaths(parts.args)
            return .command(name: parts.name, args: extracted.text, attachmentPaths: extracted.paths)

        case .user:
            return .systemFallback(subtype: message.subtype, content: message.content)

        case .assistant:
            return .assistant

        case .unrecognized:
            return .none
        }
    }

    /// The message as a guest who wrote it reads it: their own answers without the labels, the
    /// attachments as they were.
    public static func withoutAnswerLabels(_ message: Message) -> Message {
        guard message.type == .user, message.subtype == nil || message.subtype == "resent",
            let content = message.content
        else { return message }
        let typed = extractAttachments(content).text
        let read = AnswerLines.withoutLabels(typed)
        guard read != typed, let range = content.range(of: typed) else { return message }
        return message.replacingContent(content.replacingCharacters(in: range, with: read))
    }

    // MARK: - Attachments

    /// Splits trailing VM attachment paths off a message's displayed text.
    ///
    /// Takes the last `"\n\n"`-separated block; if *every* whitespace-separated token in it
    /// matches the attachment path shape, that block is the attachment list and is stripped from
    /// the returned text — otherwise the content is returned unchanged with no paths. A block
    /// with no `"\n\n"` at all (an images-only send, whose prompt is just the paths with no
    /// leading text) is itself "the last block", so this still recognises it: splitting on the
    /// separator yields one element, and the returned text is correctly empty.
    ///
    /// Two shapes are accepted, because stored messages keep the shape they were sent in: the
    /// paths alone, space-separated, and the paths one per line under the exact line
    /// ``attachmentsLabel``. The label never reaches the displayed text, and a block carrying it
    /// above anything but attachment paths is plain text.
    public static func extractAttachmentPaths(_ content: String) -> (text: String, paths: [String]) {
        let extracted = extractAttachments(content)
        return (extracted.text, extracted.paths)
    }

    /// ``extractAttachmentPaths(_:)`` that also takes out what became of each picture sent as text:
    /// the `<image-text>` block the model was given, or the `<image-note>` line saying it went as a
    /// picture, each only when its path is one of the message's attachments. `imageTexts` is keyed
    /// by that path; `text` is the typed words alone.
    public static func extractAttachments(
        _ content: String
    ) -> (text: String, paths: [String], imageTexts: [String: ImageText]) {
        let parts = content.components(separatedBy: "\n\n")
        guard let lastBlock = parts.last else { return (content, [], [:]) }

        var list = Substring(lastBlock)
        if list.hasPrefix(attachmentsLabel + "\n") { list = list.dropFirst(attachmentsLabel.count + 1) }
        let tokens = list.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty, tokens.allSatisfy(isAttachmentPathToken) else {
            return (content, [], [:])
        }

        let typed = parts.dropLast().joined(separator: "\n\n")
        let taken = takeImageTexts(typed, attached: Set(tokens))
        return (taken.text, tokens, taken.imageTexts)
    }

    /// What became of each picture a message sent as text, by its path. Empty for a message that
    /// is none of the shapes that carry attachments.
    public static func imageTexts(of message: Message) -> [String: ImageText] {
        let content = message.content ?? ""
        switch message.type {
        case .user where message.subtype == nil || message.subtype == "resent":
            return extractAttachments(content).imageTexts
        case .user where message.subtype == "command":
            return extractAttachments(MessageDisplay.commandParts(content).args).imageTexts
        default:
            return [:]
        }
    }

    /// `attachments.IMAGE_TEXT_INTRO` in the backend: how the line above a picture's text opens.
    private static let imageTextIntro = "Text read by OCR from the attached image "

    private static let imageTextRegex = try! NSRegularExpression(
        pattern: "(?:^|\n)" + imageTextIntro
            + #"[^\n]*\n<image-text path="([^"\n]*)">\n([\s\S]*?)\n</image-text>(?=\n|$)"#)

    private static let imageNoteRegex = try! NSRegularExpression(
        pattern: #"(?:^|\n)<image-note path="([^"\n]*)" state="(empty|failed)">[^\n]*</image-note>(?=\n|$)"#)

    /// `text` without the blocks and notes that name one of `attached`, and what each said. A block
    /// naming any other file is the text it is: only the backend writes one for a file the message
    /// attaches. A literal `</image-text` inside a picture's text is written `<\/image-text` by the
    /// backend and is read back here.
    private static func takeImageTexts(
        _ text: String, attached: Set<String>
    ) -> (text: String, imageTexts: [String: ImageText]) {
        guard text.contains("<image-") else { return (text, [:]) }
        var imageTexts: [String: ImageText] = [:]
        var rest = replacing(imageTextRegex, in: text) { groups in
            guard attached.contains(groups[0]) else { return nil }
            imageTexts[groups[0]] = ImageText(
                state: "ready", text: groups[1].replacingOccurrences(of: "<\\/image-text", with: "</image-text"))
            return ""
        }
        rest = replacing(imageNoteRegex, in: rest) { groups in
            guard attached.contains(groups[0]) else { return nil }
            imageTexts[groups[0]] = ImageText(state: groups[1], text: "")
            return ""
        }
        return (rest.trimmingCharacters(in: .whitespacesAndNewlines), imageTexts)
    }

    /// Replaces each match of `regex` by what `replacement` answers for its capture groups, or
    /// leaves the match as it is when that is `nil`. Text between matches is never touched.
    private static func replacing(
        _ regex: NSRegularExpression, in text: String, _ replacement: ([String]) -> String?
    ) -> String {
        let whole = text as NSString
        var result = ""
        var cursor = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: whole.length)) {
            let groups = (1..<match.numberOfRanges).map { whole.substring(with: match.range(at: $0)) }
            result += whole.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            let matched = whole.substring(with: match.range)
            result += replacement(groups) ?? matched
            cursor = match.range.location + match.range.length
        }
        result += whole.substring(from: cursor)
        return result
    }

    /// The line the backend writes above a message's attachment paths.
    static let attachmentsLabel = "Attachments referenced in this message:"

    /// `\.claude/attachments/[^/\s]+/[^/\s]+$` — recognised by directory shape, never by
    /// extension, so any file at all can be attached.
    private static let attachmentPathRegex = try! NSRegularExpression(
        pattern: #"\.claude/attachments/[^/\s]+/[^/\s]+$"#
    )

    private static func isAttachmentPathToken(_ token: String) -> Bool {
        let range = NSRange(token.startIndex..., in: token)
        return attachmentPathRegex.firstMatch(in: token, range: range) != nil
    }

    // MARK: - Tool families

    /// The nine tool families a card's icon switches on — one function so two surfaces can never
    /// independently drift onto different taxonomies.
    public static func toolFamily(_ name: String) -> String {
        let lower = name.lowercased()
        if lower == "bash" { return "bash" }
        if lower == "read" { return "read" }
        if lower.contains("edit") || lower == "write" || lower == "multiedit" { return "edit" }
        if lower == "grep" { return "grep" }
        if lower == "glob" { return "glob" }
        if lower.contains("agent") || lower == "task" { return "agent" }
        if lower == "websearch" || lower == "webfetch" { return "websearch" }
        if lower == "skill" { return "skill" }
        if lower.hasPrefix("mcp__") { return "mcp" }
        return "other"
    }
}
