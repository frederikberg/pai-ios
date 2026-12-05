import Foundation
import Observation

/// Where the reader goes after the current report leaves the path.
public enum ReportRemoval: Sendable, Equatable {
    case advance(to: String, direction: ReportPagingDirection)
    /// Nothing is left on either side: back to the list.
    case exhausted
}

/// The list a report was opened from, handed from the list to the reader that the push creates:
/// the rows in the order shown and the view they were shown in. A report opened from a link or a
/// session has none, and pages nowhere.
public struct ReportPath: Equatable, Sendable {
    public let rows: [String]
    public let view: ReportListView

    public init(rows: [String], view: ReportListView) {
        self.rows = rows
        self.view = view
    }
}

/// Carries a ``ReportPath`` from the list's tap to the reader the push creates, for that one
/// report only: a reader for any other report finds nothing.
@MainActor
public final class ReportPathRequest {
    public static let shared = ReportPathRequest()
    private var pending: (openedId: String, path: ReportPath)?

    public init() {}

    public func arm(openedId: String, path: ReportPath) {
        pending = (openedId, path)
    }

    /// The path armed for `openedId`, once; `nil` for any other report.
    public func take(openedId: String) -> ReportPath? {
        defer { pending = nil }
        guard let pending, pending.openedId == openedId else { return nil }
        return pending.path
    }
}

/// The reader's position in the list it pages through: the current report, what sits either side
/// of it, and the direction last paged in.
///
/// The path is the list as it was shown when the report was opened, held by identity. Rows leave
/// it only through the reader (archive, delete, a read report left in the Unread view) and come
/// back on an undo, in their old place; nothing the list does afterwards moves the pager.
@Observable
@MainActor
public final class ReportPagingStore {
    public private(set) var currentId: String
    /// The direction last paged in; before any move, `older`, so a first removal moves on down
    /// the list.
    public private(set) var lastDirection: ReportPagingDirection = .older
    public let view: ReportListView?

    private let order: [String]
    private var removed: Set<String> = []

    public init(openedId: String, path: ReportPath?) {
        currentId = openedId
        view = path?.view
        order = path.map { $0.rows.contains(openedId) ? $0.rows : [] } ?? []
    }

    /// Whether the report was opened from a list it can page through.
    public var hasPath: Bool { !order.isEmpty }

    /// The rows still on the path, in list order.
    public var rows: [String] { order.filter { !removed.contains($0) || $0 == currentId } }

    public var olderId: String? { neighbour(.older) }
    public var newerId: String? { neighbour(.newer) }

    public func neighbour(_ direction: ReportPagingDirection) -> String? {
        let rows = rows
        guard let index = rows.firstIndex(of: currentId) else { return nil }
        let target = direction == .older ? index + 1 : index - 1
        return rows.indices.contains(target) ? rows[target] : nil
    }

    /// The pager settled on a neighbour. `dropLeft` takes the report just left off the path (a
    /// read report left in the Unread view). Returns whether the current report changed.
    @discardableResult
    public func move(_ direction: ReportPagingDirection, dropLeft: Bool = false) -> Bool {
        guard let target = neighbour(direction) else { return false }
        if dropLeft { removed.insert(currentId) }
        currentId = target
        lastDirection = direction
        return true
    }

    /// The reader took `id` off the path (archive, unarchive in Archive, delete). Removing the
    /// current report advances in the last direction paged, falling back to the other side.
    @discardableResult
    public func remove(_ id: String) -> ReportRemoval? {
        guard id == currentId else {
            removed.insert(id)
            return nil
        }
        let target = Self.autoAdvanceTarget(neighbours: (olderId, newerId), lastDirection: lastDirection)
        removed.insert(id)
        guard let target else { return .exhausted }
        let direction: ReportPagingDirection = target == olderId ? .older : .newer
        currentId = target
        return .advance(to: target, direction: direction)
    }

    /// An undone removal: the report is on the path again, in its old place.
    public func restore(_ id: String) {
        removed.remove(id)
    }

    /// After a removal of the current report: the neighbour in the last direction paged, falling
    /// back to the other side, or `nil` (back to the list) when neither exists.
    public static func autoAdvanceTarget(
        neighbours: (older: String?, newer: String?), lastDirection: ReportPagingDirection
    ) -> String? {
        switch lastDirection {
        case .older: return neighbours.older ?? neighbours.newer
        case .newer: return neighbours.newer ?? neighbours.older
        }
    }
}
