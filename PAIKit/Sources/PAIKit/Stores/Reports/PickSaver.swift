import Foundation

/// Keeps a pick (a tapped option, or the words written under Other…) until the server has it.
///
/// A save that fails because the server or the network is away is not given up: the latest text
/// per item is held and sent again after a growing pause, at once when ``retryNow()`` is called
/// (the stream reconnected, the app came to the front) and at once when newer text arrives. A
/// refusal the server means (a closed item, a rejected value) ends the save with that error.
/// The cards of ``OpenItemsStore`` and the report page of ``ReportViewerStore`` share one saver,
/// so both draw what is still on its way.
@MainActor
public final class PickSaver {
    public typealias Send = @Sendable (_ itemId: String, _ pick: String?) async throws -> OpenItem

    /// What the saver still has to deliver for an item; `text` is `nil` for a pick taken back.
    public struct Pending: Equatable, Sendable {
        public let text: String?
    }

    private struct Entry {
        var pick: String?
        var waiters: [CheckedContinuation<OpenItem, Error>]
        var onWaiting: (@MainActor () -> Void)?
        var nap: Task<Void, Never>?
    }

    private var entries: [String: Entry] = [:]
    private let send: Send
    private let pause: @Sendable (Double) async -> Void

    /// - Parameter pause: waits that many seconds; ends early when its task is cancelled.
    public init(
        send: @escaping Send,
        pause: @escaping @Sendable (Double) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
    ) {
        self.send = send
        self.pause = pause
    }

    /// Stores `pick` on the item, however long that takes: returns the server's item once the
    /// newest pick for it landed, or throws when the server refused it. Calls made while one is
    /// on its way share its outcome, and only the newest text is sent last.
    /// `onWaiting` runs after each failed attempt that will be tried again.
    public func save(_ itemId: String, pick: String?, onWaiting: (@MainActor () -> Void)? = nil) async throws
        -> OpenItem
    {
        try await withCheckedThrowingContinuation { continuation in
            if var entry = entries[itemId] {
                entry.pick = pick
                entry.waiters.append(continuation)
                entry.onWaiting = onWaiting
                entry.nap?.cancel()
                entries[itemId] = entry
            } else {
                entries[itemId] = Entry(pick: pick, waiters: [continuation], onWaiting: onWaiting)
                Task { await run(itemId) }
            }
        }
    }

    /// The pick not yet stored for an item, if any.
    public func pending(for itemId: String) -> Pending? {
        entries[itemId].map { Pending(text: $0.pick) }
    }

    /// Ends every pause: the connection is back, or the app is in front again.
    public func retryNow() {
        for entry in entries.values { entry.nap?.cancel() }
    }

    private func run(_ itemId: String) async {
        var failures = 0
        while let entry = entries[itemId] {
            let sent = entry.pick
            do {
                let item = try await send(itemId, sent)
                guard let now = entries[itemId] else { return }
                if now.pick == sent { return finish(itemId, .success(item)) }
                failures = 0
            } catch {
                guard let now = entries[itemId] else { return }
                if now.pick != sent {
                    failures = 0
                    continue
                }
                guard Self.isTransient(error) else { return finish(itemId, .failure(error)) }
                failures += 1
                now.onWaiting?()
                let nap = Task { await pause(Self.delay(afterFailures: failures)) }
                entries[itemId]?.nap = nap
                await nap.value
                entries[itemId]?.nap = nil
            }
        }
    }

    private func finish(_ itemId: String, _ result: Result<OpenItem, Error>) {
        guard let entry = entries.removeValue(forKey: itemId) else { return }
        for waiter in entry.waiters { waiter.resume(with: result) }
    }

    /// Seconds to wait after the n-th failure in a row: 1, 2, 4 … up to 30.
    nonisolated static func delay(afterFailures failures: Int) -> Double {
        min(30, pow(2, Double(max(failures, 1) - 1)))
    }

    /// Whether sending the same pick again can succeed: the server or the network was away, not
    /// the server's verdict on the request.
    nonisolated static func isTransient(_ error: Error) -> Bool {
        if error is CancellationError { return false }
        guard let error = error as? PaiError else { return true }
        switch error {
        case .transport: return true
        case .detail(_, let status), .http(let status, _): return status >= 500 || status == 408 || status == 429
        case .decoding: return false
        }
    }
}
