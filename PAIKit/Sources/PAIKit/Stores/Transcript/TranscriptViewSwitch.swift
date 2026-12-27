import Foundation

/// How a session's transcript is shown.
public enum TranscriptView: String, Sendable {
    /// A row for every message.
    case everything
    /// What was said, with the work between folded into lines (``Conversation``).
    case conversation
}

/// Where the reader stands when one view replaces the other.
public enum TranscriptViewLanding: Equatable, Sendable {
    /// At the live edge, following it.
    case following
    /// At this message, its row's content as far below the top of the viewport. `ring`: only work was
    /// on screen, so the line that folds it is pointed out where it lands.
    case at(TranscriptRowPosition, ring: Bool)

    /// The message the landing is at; `nil` for the live edge.
    public var messageId: Int? {
        if case .at(let position, _) = self { position.messageId } else { nil }
    }
}

/// Keeps the message being read where it is across a change of view.
///
/// A message both views draw stays exactly where it is. And the way back is remembered: where the
/// reader stood in the view that left the screen, whatever row that was, so changing there and back
/// ends exactly where it began for as long as they have not moved in between. Whatever moves the
/// reader (a drag, a jump) calls ``forget()``.
public struct TranscriptViewSwitch: Sendable {

    /// What of a message must show for it to be the one being read: a line of its text.
    public static let readableHeight = 24.0
    /// Where the line lands that folds everything the reader had on screen.
    public static let landedLineOffset = 8.0

    private struct Left {
        let view: TranscriptView
        /// `nil` for following the live edge.
        let place: TranscriptRowPosition?
    }

    private var left: Left?
    private var isLooking = false

    public init() {}

    /// During a look the way back stays, whatever is read there.
    public mutating func forget() { if !isLooking { left = nil } }

    /// The view just left is only being looked away from: the reader goes back to where they were in it.
    public mutating func beginLook() { isLooking = left != nil }

    /// Where the reader comes to in the other view than `shown`, which is remembered as left.
    ///
    /// - Parameters:
    ///   - top: The row at the top of the viewport, whatever row it is.
    ///   - readable: The rows of which ``readableHeight`` shows, top to bottom.
    ///   - conversation: The loaded messages folded, whichever view is shown.
    ///   - isLoaded: Whether a message can be landed on.
    /// Returns `nil` when nothing is on screen to go by.
    public mutating func leave(
        _ shown: TranscriptView, isFollowing: Bool, top: TranscriptRowPosition?, readable: [TranscriptRowPosition],
        conversation: Conversation, isLoaded: (Int) -> Bool
    ) -> TranscriptViewLanding? {
        guard isFollowing || top != nil else { return nil }
        isLooking = false
        let next: TranscriptView = shown == .everything ? .conversation : .everything
        let back = left?.view == next ? left : nil
        left = Left(view: shown, place: isFollowing ? nil : top)

        if let back {
            guard let place = back.place else { return .following }
            if isLoaded(place.messageId) { return .at(place, ring: false) }
        }
        guard !isFollowing, let top else { return .following }
        if let read = readable.first(where: { conversation.isRow($0.messageId) }) { return .at(read, ring: false) }
        switch next {
        case .conversation:
            return .at(
                TranscriptRowPosition(messageId: top.messageId, offset: Self.landedLineOffset),
                ring: !conversation.isRow(top.messageId))
        case .everything:
            let first = conversation.firstMessage(ofRow: top.messageId) ?? top.messageId
            return .at(TranscriptRowPosition(messageId: first, offset: top.offset), ring: false)
        }
    }
}
