import Foundation
import Observation

/// The reader of the Reports app: the report on screen, the ones either side of it on the path
/// it was opened from, and what moving between them does to each. One ``ReportViewerStore`` per
/// report, made on first need and kept while the reader is open, so paging back finds the report
/// as it was left.
///
/// Rules of the path (``ReportPagingStore``): archive, unarchive in the Archive view and delete
/// take the report off it and move on in the direction last paged; in the Unread view a report
/// left while read drops off it; mark unread keeps it.
@MainActor
@Observable
public final class ReportReader {
    public let paging: ReportPagingStore

    @ObservationIgnored private var stores: [String: ReportViewerStore] = [:]
    @ObservationIgnored private var preparing: Set<String> = []
    @ObservationIgnored private let makeStore: @MainActor (String) -> ReportViewerStore
    @ObservationIgnored private let log: @MainActor (String) -> Void

    /// - Parameter log: one line per decision the reader takes, for the diagnostics log.
    public init(
        openedId: String, path: ReportPath?, makeStore: @escaping @MainActor (String) -> ReportViewerStore,
        log: @escaping @MainActor (String) -> Void = { _ in }
    ) {
        paging = ReportPagingStore(openedId: openedId, path: path)
        self.makeStore = makeStore
        self.log = log
    }

    /// The store of the report on screen.
    public var current: ReportViewerStore { store(for: paging.currentId) }

    /// The store of `id`, made (not loaded) on first need.
    public func store(for id: String) -> ReportViewerStore {
        if let store = stores[id] { return store }
        let store = makeStore(id)
        stores[id] = store
        return store
    }

    /// Loads `id`'s report and page once.
    public func prepare(_ id: String) async {
        let store = store(for: id)
        guard store.report == nil, store.errorMessage == nil, !preparing.contains(id) else { return }
        preparing.insert(id)
        await store.load()
        preparing.remove(id)
    }

    /// How many reports either side of the current one are fetched ahead.
    static let prefetchDepth = 2

    /// Fetches the reports and pages either side of the current one, the nearest first, so a swipe
    /// finds them ready; the pager gives the two next to it their web views at once.
    public func prepareNeighbours() async {
        let rows = paging.rows
        guard let at = rows.firstIndex(of: paging.currentId) else { return }
        for step in 1...Self.prefetchDepth {
            for index in [at + step, at - step] where rows.indices.contains(index) { await prepare(rows[index]) }
        }
    }

    /// The pager settled on the neighbour in `direction`: the report left is left (its time on
    /// screen recorded in the background), the new one counts as opened. The path moves at once,
    /// so the pager can lay out the new neighbours in the same frame. Returns whether the current report changed.
    @discardableResult
    public func move(_ direction: ReportPagingDirection, via: String) -> Bool {
        let leaving = current
        guard let target = paging.neighbour(direction) else {
            log("move refused dir=\(direction.rawValue) via=\(via): no neighbour")
            return false
        }
        let drop = paging.view == .unread && leaving.report?.unread == false
        paging.move(direction, dropLeft: drop)
        log(
            "settle from=\(leaving.reportID) to=\(target) dir=\(direction.rawValue) via=\(via) dropLeft=\(drop) "
                + "path=\(paging.rows.count)")
        Task { await leaving.leave() }
        current.appeared()
        return true
    }

    /// The report on screen left the path (archived, unarchived in the Archive view, deleted):
    /// where the reader goes now. The new report counts as opened.
    public func removeCurrent() -> ReportRemoval {
        let leaving = current
        let removal = paging.remove(leaving.reportID) ?? .exhausted
        log("remove id=\(leaving.reportID) -> \(removal) lastDirection=\(paging.lastDirection.rawValue)")
        Task { await leaving.leave() }
        if case .advance = removal { current.appeared() }
        return removal
    }

    /// Every store's report as last read, for the list to take over when the reader closes.
    public var reports: [DynamicReport] { stores.values.compactMap(\.report) }
}
