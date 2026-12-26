import Foundation
import Observation

public protocol OpenItemsApiClient: Sendable {
    func getOpenItems() async throws -> OpenItemsResponse
    func pickOpenItem(id: String, pick: String?) async throws -> OpenItem
    func dismissOpenItem(id: String) async throws -> OpenItem
    func todoOpenItem(id: String) async throws -> OpenItem
    func reopenOpenItem(id: String) async throws -> OpenItem
    func answerDecision(
        sessionId: String, number: Int, answer: String, updatedAt: String, clientMessageId: String
    ) async throws
    func transferOpenItem(id: String, to target: TransferTarget) async throws -> OpenItem
    func transferDynamicReport(id: String, to target: TransferTarget) async throws -> DynamicReport
}

extension PaiApiClient: OpenItemsApiClient {}

/// Every open item of the caller's namespaces, decisions and suggestions alike: the Open items tab,
/// the session's pin, the New Session screen's block and the Reports tile's count all read it.
/// A pick is stored on the item on the server (visible on every device, editable until sent); this
/// store holds no pick of its own. App-wide, refreshed on the notification stream's `decisions`
/// event, on every stream (re)connect and when a view of items appears.
///
/// A Todo or Dismiss leaves the item in ``items`` (state `todo` or `dismissed`) until
/// ``clearClosed()``, so its card can show Undo where it stood.
@MainActor
@Observable
public final class OpenItemsStore {
    public private(set) var items: [OpenItem] = []
    public private(set) var errorMessage: String?
    /// The items whose write is in flight.
    public private(set) var busy: Set<String> = []

    /// Holds every pick until the server has it; the report page's store shares it.
    public let pickSaver: PickSaver
    private let api: OpenItemsApiClient
    private let capabilities: @MainActor () -> Capabilities
    /// Reads are numbered as they start; a response applies only when it is newer than the last one
    /// applied, so a slower older read never overwrites a newer one.
    private var loadSequence = 0
    private var appliedLoad = 0
    private var pickSequences: [String: Int] = [:]
    /// One message id per item, so a tap repeated after a lost answer sends nothing twice.
    private var answerMessageIds: [String: String] = [:]
    /// Items closed here and still shown with their Undo; a read keeps them.
    private var keptClosed: [String: OpenItem] = [:]

    public init(api: OpenItemsApiClient, capabilities: @escaping @MainActor () -> Capabilities) {
        self.api = api
        self.capabilities = capabilities
        pickSaver = PickSaver(send: { id, pick in try await api.pickOpenItem(id: id, pick: pick) })
    }

    // MARK: Reading

    /// The items that wait, closed-here ones left out.
    public var openItems: [OpenItem] { items.filter { $0.state == .open } }
    public var openDecisions: Int { openItems.filter { $0.kind == .decision }.count }
    public var openSuggestions: Int { openItems.filter { $0.kind == .act }.count }
    public var sections: OpenItemSections { OpenItemSections(items: items) }

    /// "Open items · 4 + 96": the tab's label, a zero part left out.
    public var tabTitle: String {
        switch (openDecisions, openSuggestions) {
        case (0, 0): "Open items"
        case (let d, 0): "Open items · \(d)"
        case (0, let s): "Open items · \(s)"
        case (let d, let s): "Open items · \(d) + \(s)"
        }
    }

    /// One session's items (closed-here included), in reading order.
    public func items(ofSession sessionId: String) -> [OpenItem] {
        items.filter { $0.owner.sessionId == sessionId }
    }

    /// The items that go along with the next new session.
    public var slotItems: [OpenItem] { items.filter { $0.owner.kind == .new } }

    /// One report's items.
    public func items(inReport reportId: String) -> [OpenItem] {
        items.filter { $0.report?.id == reportId }
    }

    /// Reads every open item again. Best-effort: a failed read keeps what was shown.
    public func refresh() async {
        guard capabilities().canOpenDecisions else { return }
        loadSequence += 1
        let sequence = loadSequence
        do {
            let response = try await api.getOpenItems()
            guard sequence > appliedLoad else { return }
            appliedLoad = sequence
            let ids = Set(response.items.map(\.id))
            var merged: [OpenItem] = []
            for item in response.items { merged.append(withPendingPick(keptClosed[item.id] ?? item)) }
            for closed in keptClosed.values where !ids.contains(closed.id) { merged.append(closed) }
            items = merged
            errorMessage = nil
        } catch {
            errorMessage = Self.message(for: error, fallback: "The open items could not be loaded.")
        }
    }

    // MARK: Writing

    /// Stores `pick` on the item at once on screen, then on the server; `nil` clears it. A save the
    /// server or the network cannot take now is tried again until it lands.
    public func pick(_ item: OpenItem, _ pick: String?) async {
        let text = pick?.trimmingCharacters(in: .whitespacesAndNewlines)
        let stored = (text?.isEmpty ?? true) ? nil : text
        let sequence = (pickSequences[item.id] ?? 0) + 1
        pickSequences[item.id] = sequence
        replace(item.id) { $0.picking(stored) }
        do {
            let saved = try await pickSaver.save(item.id, pick: stored) { [weak self] in
                guard self?.pickSequences[item.id] == sequence else { return }
                self?.errorMessage = "Not saved yet: trying again."
            }
            // Later keystrokes already replaced the pick; the answer to an older write must not undo them.
            guard pickSequences[item.id] == sequence else { return }
            replace(item.id) { _ in saved }
            errorMessage = nil
        } catch {
            guard pickSequences[item.id] == sequence else { return }
            errorMessage = Self.message(for: error, fallback: "That pick could not be saved.")
            await refresh()
        }
    }

    /// A tap on an offered answer: it becomes the pick, or the pick goes when it already says it.
    public func choose(_ option: String, for item: OpenItem) async {
        await pick(item, item.isPicked(option) ? nil : option)
    }

    /// Sends one item's answer to its session now, without the composer. Returns whether it went.
    @discardableResult
    public func send(_ answer: String, for item: OpenItem) async -> Bool {
        guard let sessionId = item.owner.sessionId, let number = item.number, !busy.contains(item.id) else {
            return false
        }
        busy.insert(item.id)
        defer { busy.remove(item.id) }
        let messageId = answerMessageIds[item.id] ?? UUID().uuidString.lowercased()
        answerMessageIds[item.id] = messageId
        do {
            try await api.answerDecision(
                sessionId: sessionId, number: number, answer: answer, updatedAt: item.updatedAt,
                clientMessageId: messageId)
            errorMessage = nil
            await refresh()
            return true
        } catch {
            errorMessage = Self.message(for: error, fallback: "That could not be sent.")
            await refresh()
            return false
        }
    }

    /// The recommendation as the pick of every open decision that has none.
    public func pickAllRecommended(_ scope: [OpenItem]) async {
        for item in scope
        where item.state == .open && item.kind == .decision && item.pick == nil
            && !item.recommendation.isEmpty
        {
            await pick(item, item.recommendation)
        }
    }

    /// Todo or Dismiss: the item closes on the server and stays in ``items`` for its Undo. Returns
    /// whether it closed.
    @discardableResult
    public func close(_ item: OpenItem, as closing: Closing) async -> Bool {
        busy.insert(item.id)
        defer { busy.remove(item.id) }
        do {
            let closed: OpenItem
            switch closing {
            case .dismissed: closed = try await api.dismissOpenItem(id: item.id)
            case .todo: closed = try await api.todoOpenItem(id: item.id)
            }
            keptClosed[item.id] = closed
            replace(item.id) { _ in closed }
            errorMessage = nil
            return true
        } catch {
            errorMessage = Self.message(for: error, fallback: "That could not be saved.")
            await refresh()
            return false
        }
    }

    public enum Closing: Sendable { case dismissed, todo }

    /// Undo of a Todo or Dismiss.
    public func reopen(_ item: OpenItem) async {
        busy.insert(item.id)
        defer { busy.remove(item.id) }
        do {
            let reopened = try await api.reopenOpenItem(id: item.id)
            keptClosed[item.id] = nil
            replace(item.id) { _ in reopened }
            errorMessage = nil
        } catch {
            errorMessage = Self.message(for: error, fallback: "That could not be undone.")
            await refresh()
        }
    }

    /// Dismisses every open item of `group`, one after the other.
    public func dismissAll(in group: OpenItemGroup) async {
        for item in group.items where item.state == .open { await close(item, as: .dismissed) }
    }

    /// Drops the closed-here items from the list: call when the view that showed their Undo leaves.
    public func clearClosed() {
        keptClosed = [:]
        items.removeAll { $0.state != .open }
    }

    /// Moves a free item. Returns the words for a toast on success, `nil` when it failed (the
    /// reason is in ``errorMessage``).
    @discardableResult
    public func transfer(_ item: OpenItem, to target: TransferTarget) async -> Bool {
        busy.insert(item.id)
        defer { busy.remove(item.id) }
        do {
            _ = try await api.transferOpenItem(id: item.id, to: target)
            errorMessage = nil
            await refresh()
            return true
        } catch {
            errorMessage = Self.message(for: error, fallback: "That could not be moved.")
            return false
        }
    }

    /// Moves a report and its open items. Returns whether it was taken.
    @discardableResult
    public func transferReport(id: String, to target: TransferTarget) async -> Bool {
        do {
            _ = try await api.transferDynamicReport(id: id, to: target)
            errorMessage = nil
            await refresh()
            return true
        } catch {
            errorMessage = Self.message(for: error, fallback: "That could not be moved.")
            return false
        }
    }

    /// Picks the connection came back for, or the app came to the front for, are sent again now.
    public func retryPicks() { pickSaver.retryNow() }

    // MARK: Helpers

    /// The item as the reader last left it: a pick still on its way to the server stays shown.
    private func withPendingPick(_ item: OpenItem) -> OpenItem {
        guard item.state == .open, let pending = pickSaver.pending(for: item.id) else { return item }
        return item.picking(pending.text)
    }

    private func replace(_ id: String, with change: (OpenItem) -> OpenItem) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index] = change(items[index])
    }

    /// The server's own words for a refusal, else the fallback.
    nonisolated static func message(for error: Error, fallback: String) -> String {
        guard let error = error as? PaiError else { return fallback }
        if case .http(409, _) = error { return "This item was answered, closed or changed meanwhile." }
        return error.userMessage
    }
}
