import Foundation
import Observation

/// What `SessionWorkersStore` needs from the API; `PaiApiClient` conforms structurally.
public protocol WorkersApiClient: Sendable {
    func getWorkers(startedBy sessionId: String) async throws -> [Session]
}

extension PaiApiClient: WorkersApiClient {}

/// The workers one session started: sessions an agent started on its own account, hidden from the
/// list and found from their starter. The session list pages, so a worker older than the loaded
/// pages comes from the starter's own request; the rows the list holds win, since they are live.
@MainActor
@Observable
public final class SessionWorkersStore {
    public let starterId: String
    public private(set) var fetched: [Session] = []
    private let api: any WorkersApiClient

    public init(starterId: String, api: any WorkersApiClient) {
        self.starterId = starterId
        self.api = api
    }

    /// Reads the starter's workers; a failed read keeps what was known.
    public func load() async {
        guard let found = try? await api.getWorkers(startedBy: starterId) else { return }
        fetched = found
    }

    /// The workers, newest activity first: every fetched one, as the list holds it where it does,
    /// plus any the list holds that the request did not return yet.
    public func workers(in synced: [Session]) -> [Session] {
        var byId: [String: Session] = [:]
        for session in fetched where session.startedBySessionId == starterId { byId[session.id] = session }
        for session in synced where session.startedBySessionId == starterId { byId[session.id] = session }
        return byId.values.sorted { Self.activity(of: $0) > Self.activity(of: $1) }
    }

    private static func activity(of session: Session) -> String {
        session.lastActivityAt ?? session.createdAt ?? ""
    }
}

/// The words of the workers chip and list, the same as the web's.
public enum WorkersPresenter {
    /// `1 worker`, `3 workers`.
    public static func label(count: Int) -> String {
        "\(count) \(count == 1 ? "worker" : "workers")"
    }

    /// A worker that waits on the person: a question, a grant prompt or an attention state.
    public static func wantsYou(_ worker: Session) -> Bool {
        worker.state == .blocked || worker.state == .attention
    }

    /// The chip's spoken form.
    public static func chipDescription(count: Int, waiting: Bool) -> String {
        waiting ? label(count: count) + ", one waits on you" : label(count: count)
    }

    public static let listHeader = "Started by this session"
    public static let waitsOnYou = "Waits on you"

    /// What a worker row names it by in the model line: the server's badge words, else its label.
    public static func modelName(of worker: Session, catalog: SessionModelCatalog) -> String? {
        let id = worker.pendingModel ?? worker.model ?? catalog.defaultModel
        guard let entry = catalog.entry(id) else { return nil }
        return entry.badgeLabel ?? entry.label
    }

    /// `Started by <title>` under a worker's title; the starter's title may not be loaded yet.
    public static func startedByLine(starterTitle: String?) -> String {
        "Started by " + (starterTitle ?? "another session")
    }

    public static let hiddenChipLabel = "Hidden"
    public static let hiddenChipHint = "Hidden from the session list. Press to show it there again."
}
