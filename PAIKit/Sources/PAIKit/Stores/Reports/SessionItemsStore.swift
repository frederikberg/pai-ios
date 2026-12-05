import Foundation
import Observation

public protocol SessionItemsApiClient: Sendable {
    func getSessionItems(sessionId: String) async throws -> OpenItemsResponse
}

extension PaiApiClient: SessionItemsApiClient {}

/// Every open item, in any state, of each session a transcript shows: what the cards inside its
/// replies draw, open ones and closed ones alike. Port of the web's `bySession` in
/// `stores/openItems.ts`.
///
/// The live state of an item stays ``OpenItemsStore``'s, the one store every card writes through:
/// ``items(ofSession:)`` lays its items over this listing, so a pick made in a reply, in the pin or
/// in a report shows in all three at once. This store only adds what the open list leaves out (the
/// closed items, which keep their place in the reply) and the numbers a reply's markers name.
@MainActor
@Observable
public final class SessionItemsStore {
    /// Each watched session's items as the server last listed them. Absent until first read.
    public private(set) var listed: [String: [OpenItem]] = [:]

    private let api: SessionItemsApiClient
    private let openItems: OpenItemsStore
    private let capabilities: @MainActor () -> Capabilities
    /// Returns once `/api/me` has answered (or failed), so a read asked for at a cold start is made
    /// when the role is known instead of being dropped.
    private let awaitKnown: @MainActor () async -> Void
    /// Reads are numbered as they start; one applies only when it is newer than the last applied,
    /// so a slower older read never overwrites a newer one, and a newer one that failed voids none.
    private var sequences: [String: Int] = [:]
    private var applied: [String: Int] = [:]
    /// How many shown transcripts watch each session.
    private var watchers: [String: Int] = [:]

    public init(
        api: SessionItemsApiClient, openItems: OpenItemsStore, capabilities: @escaping @MainActor () -> Capabilities,
        awaitKnown: @escaping @MainActor () async -> Void
    ) {
        self.api = api
        self.openItems = openItems
        self.capabilities = capabilities
        self.awaitKnown = awaitKnown
    }

    /// Whether this account sees open items at all.
    public var mayDecide: Bool { capabilities().canOpenDecisions }

    /// One session's items with their live state, `nil` before the session's first read.
    public func items(ofSession sessionId: String) -> [OpenItem]? {
        guard let listed = listed[sessionId] else { return nil }
        return Self.merged(listed: listed, live: openItems.items, sessionId: sessionId)
    }

    /// The listing with each item the open list holds for this session in its place (its pick, or
    /// its close a moment before the next read), and the session's open items the listing does not
    /// have yet at the end. An item the open list shows under another owner was moved away; the
    /// listing keeps it until the next read brings its `moved` line.
    public nonisolated static func merged(listed: [OpenItem], live: [OpenItem], sessionId: String) -> [OpenItem] {
        var ours: [String: OpenItem] = [:]
        for item in live where item.owner.sessionId == sessionId { ours[item.id] = item }
        var merged: [OpenItem] = []
        var seen = Set<String>()
        for item in listed {
            merged.append(ours[item.id] ?? item)
            seen.insert(item.id)
        }
        for item in live where item.owner.sessionId == sessionId && !seen.contains(item.id) {
            merged.append(item)
        }
        return merged
    }

    /// Keeps one session's items read while a transcript of it is shown, starting with a read now.
    /// Pair every call with ``unwatch(sessionId:)``.
    public func watch(sessionId: String) async {
        watchers[sessionId, default: 0] += 1
        await load(sessionId)
    }

    public func unwatch(sessionId: String) {
        let left = (watchers[sessionId] ?? 1) - 1
        watchers[sessionId] = left > 0 ? left : nil
    }

    /// Reads every watched session again: on the stream's `decisions` event and when it
    /// (re)connects. Best-effort: a failed read keeps what the cards showed.
    public func refresh() async {
        for sessionId in watchers.keys.sorted() {
            await load(sessionId)
        }
    }

    private func load(_ sessionId: String) async {
        await awaitKnown()
        guard mayDecide else { return }
        let sequence = (sequences[sessionId] ?? 0) + 1
        sequences[sessionId] = sequence
        guard let response = try? await api.getSessionItems(sessionId: sessionId),
            sequence > (applied[sessionId] ?? 0)
        else { return }
        applied[sessionId] = sequence
        listed[sessionId] = response.items
    }
}
