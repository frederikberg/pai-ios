import Foundation

/// Keeps what is read where it is while the list takes another width and every row wraps anew, as when the
/// device is turned.
///
/// The row at the top of the screen stays there. A row that begins above it changes its height with the
/// width, so the part of it that is above the screen changes with it: held by points, a long message would
/// be scrolled past. And the way back is exact: the place first left is remembered with its width, and coming
/// to that width again leads to it for as long as the reader has not moved in between.
public struct TranscriptWidthPlace: Equatable, Sendable {

    /// A row's content on screen: how far below the top it begins, and how tall it is.
    public struct Row: Equatable, Sendable {
        public let id: Int
        public let offset: Double
        public let height: Double

        public init(id: Int, offset: Double, height: Double) {
            self.id = id
            self.offset = offset
            self.height = height
        }
    }

    private struct Left: Equatable {
        let row: Row
        let width: Double
        /// Where the row was put at the other width, which is where it still is unless the reader moved.
        var offset: Double
    }

    private var left: Left?
    /// The row held, if any.
    public var heldRow: Int? { left?.row.id }

    public init() {}

    /// The row to hold as the list leaves `width`: the one held before while it is where it was put,
    /// otherwise the one at the top. `row` finds one as it is on screen.
    ///
    /// `chosen` is a row on screen to hold before any other, as the line whose steps take the width.
    public mutating func leave(width: Double, top: Row, chosen: Row? = nil, row: (Int) -> Row?) -> Row {
        let top = chosen ?? top
        if let left, chosen == nil || chosen?.id == left.row.id, let now = row(left.row.id),
            abs(now.offset - left.offset) < 1
        {
            return now
        }
        left = Left(row: top, width: width, offset: top.offset)
        return top
    }

    /// Where the content of `held` goes in a list `width` wide, in which it is `height` tall.
    public func offset(of held: Row, height: Double, width: Double) -> Double {
        if let left, left.row.id == held.id, left.width == width { return left.row.offset }
        guard held.offset < 0, held.height > 0 else { return held.offset }
        return held.offset * height / held.height
    }

    /// Where the row held came to, which the ends of the list can make another place than the one asked for.
    public mutating func put(at offset: Double) { left?.offset = offset }

    /// The list moved by itself, as one at its end does when it becomes taller: a row that was where it was
    /// put is still held, where it is now.
    public mutating func move(from offset: Double, to next: Double) {
        if let left, abs(offset - left.offset) < 1 { put(at: next) }
    }

    /// Nothing is held: the reader follows the end.
    public mutating func forget() { left = nil }
}
