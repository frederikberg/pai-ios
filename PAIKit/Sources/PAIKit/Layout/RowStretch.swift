import Foundation

/// The part of a long list that is laid out: one contiguous stretch of its rows, named by its first and
/// last one, so that rows joining the list at either side are not in it until the reader nears them.
///
/// A row has to be measured before it can be laid out, and a run of work can be thousands of rows: all of
/// them at once would hold the screen for seconds. The stretch starts where the reader does and takes in
/// more as they near an edge of it. What it holds it keeps, since a measured row off screen costs next to
/// nothing; only a list that is followed at its end lets go of its start.
public struct RowStretch: Equatable, Sendable {

    /// Rows added at a time, and to begin with.
    public static let page = 60
    /// Past this many a stretch that follows the end is cut back to its newest ones.
    static let mostFollowed = 400
    static let keptFollowed = 120

    private let first: Int
    private let last: Int

    /// `ids` are the list's, rising; two rows may share one.
    private init(_ ids: [Int], from: Int, to: Int) {
        guard !ids.isEmpty else {
            (first, last) = (0, 0)
            return
        }
        let start = min(max(0, from), ids.count - 1)
        first = ids[start]
        last = ids[max(start, min(to, ids.count) - 1)]
    }

    public static func atStart(of ids: [Int]) -> RowStretch { RowStretch(ids, from: 0, to: page) }

    public static func atEnd(of ids: [Int]) -> RowStretch { RowStretch(ids, from: ids.count - page, to: ids.count) }

    /// This stretch where it shows `id` already, otherwise one around it.
    public func showing(_ id: Int, of ids: [Int]) -> RowStretch {
        let at = Self.index(from: id, in: ids)
        let extent = extent(in: ids)
        if extent.contains(at) || (at >= ids.count && extent.upperBound == ids.count) { return self }
        return RowStretch(ids, from: at - Self.page / 2, to: at + Self.page / 2)
    }

    /// Where the stretch lies in the list as it is now.
    public func extent(in ids: [Int]) -> Range<Int> {
        let from = Self.index(from: first, in: ids)
        return from..<max(from, Self.index(from: last + 1, in: ids))
    }

    /// This stretch with all that has been added at the list's end, for a reader who follows it.
    public func reachingEnd(of ids: [Int]) -> RowStretch {
        RowStretch(ids, from: extent(in: ids).lowerBound, to: ids.count)
    }

    /// The stretch for a reader near its top or its bottom edge or neither; the same one where nothing
    /// is to change.
    public func fitted(to ids: [Int], nearTop: Bool, nearBottom: Bool, isFollowing: Bool) -> RowStretch {
        let extent = extent(in: ids)
        if isFollowing, extent.count > Self.mostFollowed {
            return RowStretch(ids, from: extent.upperBound - Self.keptFollowed, to: extent.upperBound)
        }
        // One side at a time: rows joined on one end leave the others in place.
        if nearTop, extent.lowerBound > 0 {
            return RowStretch(ids, from: extent.lowerBound - Self.page, to: extent.upperBound)
        }
        if nearBottom, extent.upperBound < ids.count {
            return RowStretch(ids, from: extent.lowerBound, to: extent.upperBound + Self.page)
        }
        return self
    }

    /// The position of the first of `ids` that is `id` or comes after it.
    private static func index(from id: Int, in ids: [Int]) -> Int {
        var low = 0
        var high = ids.count
        while low < high {
            let middle = (low + high) / 2
            if ids[middle] < id { low = middle + 1 } else { high = middle }
        }
        return low
    }
}
