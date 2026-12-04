import Foundation

/// A session linked to a todo by pasting its id: the session's own id, or its conversation's
/// (what "Copy conversation id" copies), bare or inside a session link. Port of the web's
/// `detail/links.ts` session lookup.
public enum TodoSessionLink {
    public static let notFound = "No session with that id that you can see."
    public static let notAnId = "Paste a session id or a session link."

    /// The id in what was pasted, or `nil` when it holds none.
    public static func pastedId(_ text: String) -> String? {
        let pattern = #"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}"#
        guard let range = text.range(of: pattern, options: .regularExpression) else { return nil }
        return text[range].lowercased()
    }

    /// The session `id` names among the rows a lookup returned: the row with that id, else the
    /// conversation's, preferring one that is not closed, then the newest activity.
    public static func session(for id: String, in rows: [Session]) -> Session? {
        if let own = rows.first(where: { $0.id.lowercased() == id }) { return own }
        let conversation = rows.filter { $0.claudeSessionId?.lowercased() == id }
        let open = conversation.filter { $0.state != .closed }
        return (open.isEmpty ? conversation : open).max { ($0.lastActivityAt ?? "") < ($1.lastActivityAt ?? "") }
    }
}
