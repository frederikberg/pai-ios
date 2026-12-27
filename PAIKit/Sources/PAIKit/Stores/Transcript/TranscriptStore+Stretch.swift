import Foundation

/// A window as it was before it was cut, to join on again.
public struct TranscriptStretch: Sendable {
    let messages: [Message]
    let window: TranscriptWindow
}

extension TranscriptStore {

    /// Leaves about `keep` messages around `messageId` of a window holding more than `limit`, and
    /// hands back what was loaded; `nil` where nothing was cut.
    ///
    /// The conversation can have loaded a whole day, because folded it is few rows; the full view
    /// lays out every loaded message, so it gets the stretch the reader comes to and pages from there.
    ///
    /// A page still on its way belongs to an edge that is gone. Whoever asked for it drops it, by
    /// asking whether the message it was to join is still loaded.
    public func cutAround(_ messageId: Int, sessionId: String, keep: Int, whenOver limit: Int) -> TranscriptStretch? {
        guard let loaded = messages[sessionId], loaded.count > limit, keep > 0,
            let at = loaded.firstIndex(where: { $0.id >= messageId })
        else { return nil }
        // Near an end the stretch reaches that end, and as far the other way as it may.
        let from = max(0, min(at - keep / 2, loaded.count - keep))
        let kept = Array(loaded[from..<(from + keep)])
        let before = window(for: sessionId)
        var win = before
        win.oldestLoadedId = kept.first?.id
        win.hasOlder = before.hasOlder || from > 0
        win.newestLoadedId = kept.last?.id
        win.hasNewer = before.hasNewer || from + keep < loaded.count
        messages[sessionId] = kept
        windows[sessionId] = win.withoutPaging
        return TranscriptStretch(messages: loaded, window: before)
    }

    /// Joins a stretch loaded before back onto the window, where the two still share messages: two
    /// contiguous stretches of one conversation whose ids overlap are one.
    public func widen(with stretch: TranscriptStretch, sessionId: String) {
        guard let loaded = messages[sessionId], let first = loaded.first?.id, let last = loaded.last?.id,
            let stretchFirst = stretch.messages.first?.id, let stretchLast = stretch.messages.last?.id,
            stretchLast >= first, stretchFirst <= last
        else { return }
        let joined = Self.merged(stretch.messages, with: loaded)
        let newest = joined.last?.id ?? last
        // What arrived beyond the cut window and is in the stretch is loaded now; the rest is still
        // to come.
        let pending = (pendingNewerIds[sessionId] ?? []).filter { $0 > newest }
        pendingNewerIds[sessionId] = pending.isEmpty ? nil : pending
        var win = window(for: sessionId)
        win.hasOlder = stretchFirst < first ? stretch.window.hasOlder : win.hasOlder
        win.hasNewer = (stretchLast > last ? stretch.window.hasNewer : win.hasNewer) || !pending.isEmpty
        win.oldestLoadedId = joined.first?.id
        win.newestLoadedId = newest
        messages[sessionId] = joined
        windows[sessionId] = win.withoutPaging
    }
}

extension TranscriptWindow {
    /// The same window with no page on its way.
    fileprivate var withoutPaging: TranscriptWindow {
        var window = self
        window.loadingOlder = false
        window.loadingNewer = false
        window.olderError = nil
        window.newerError = nil
        return window
    }
}
