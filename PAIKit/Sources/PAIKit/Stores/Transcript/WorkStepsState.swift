import Foundation
import Observation

/// Which steps are open beside or over the conversation of a session, and what they hold
/// (``StepsContent``).
///
/// The transcript's list hands over what it shows (``update(_:)``) and asks for steps where a search or a
/// link leads into folded work (``reach(_:)``); the session's screen draws them. Neither knows the other.
@MainActor
@Observable
public final class WorkStepsState {

    /// What the conversation view shows, as of its last pass.
    public struct Transcript {
        public let rows: [ConversationRow]
        /// The messages they fold, as stored. Asked for when steps are open and not held: a second owner
        /// of that array makes every arriving message copy all of it.
        public let loaded: () -> [Message]
        /// `nil` while nobody knows yet, which is not standing still.
        public let turn: WorkLineState.Turn?
        /// The newest message loaded is the session's newest.
        public let isAtTail: Bool
        /// The lines whose work reaches past what is loaded.
        public let openEnded: Set<Int>
        /// The message as this reader reads it.
        public let reading: (Message) -> Message

        public init(
            rows: [ConversationRow], loaded: @escaping () -> [Message], turn: WorkLineState.Turn?, isAtTail: Bool,
            openEnded: Set<Int> = [], reading: @escaping (Message) -> Message = { $0 }
        ) {
            self.rows = rows
            self.loaded = loaded
            self.turn = turn
            self.isAtTail = isAtTail
            self.openEnded = openEnded
            self.reading = reading
        }
    }

    /// What the steps are to bring into view.
    public struct Target: Equatable, Sendable {
        public let messageId: Int
        /// The occurrence of a search term; `nil` for the whole row.
        public let hit: TranscriptSearchHit?
        /// A link's: the row is ringed for a moment. A search rings its own.
        public let isLink: Bool

        public init(messageId: Int, hit: TranscriptSearchHit? = nil, isLink: Bool = false) {
            self.messageId = messageId
            self.hit = hit
            self.isLink = isLink
        }
    }

    public struct Steps {
        public let content: StepsContent
        public let summary: WorkSummary
        /// Tells two openings apart: the second starts from its own beginning.
        public let visit: Int
        /// They go on with what the running turn does next.
        public let isOnward: Bool
        /// Something of this work is not loaded, so nothing in it can be counted.
        public let isOpenEnded: Bool
        /// What the turn is doing, where these steps are part of it.
        public let live: WorkLineState.Turn?
        /// The answer this work led to; `nil` while there is none, and where something else came of it.
        public let answer: Message?
        public let previousLine: Int?
        public let nextLine: Int?
        /// The running line, where these steps are not the ones that take in what is done next.
        public let latestLine: Int?

        public var ending: String? { content.ending(onward: isOnward, summary: summary) }
    }

    /// Where a reader is in a list of steps.
    public enum Place: Equatable, Sendable {
        case end
        /// At this row, and what leads back to where it was at another width.
        case at(TranscriptWidthPlace.Row, TranscriptWidthPlace)
    }

    /// The steps shown; `nil` while none are open.
    public private(set) var steps: Steps?
    public private(set) var isOpen = false
    /// The lines whose steps are shown.
    public private(set) var openLines: Set<Int> = []
    /// What a search or a link leads to. `asked` tells two askings for the same thing apart.
    public private(set) var target: (target: Target, asked: Int)?
    /// Whether the reader stands at the end and goes on with what is done.
    public private(set) var isFollowing = false
    /// How often the reader asked to be taken to the end.
    public private(set) var endAsked = 0
    /// The step the full view is looked at from, and how far below the top of the window it is to stay;
    /// `nil` outside of such a look. The setting stays as it is.
    public private(set) var look: TranscriptRowPosition?
    /// The steps cover the conversation, or part of it, rather than standing beside it.
    @ObservationIgnored public var covers = true
    /// Where the reader is in the steps of this visit, for a list of them that is taken away and comes
    /// back: a look at the full view, a window that changes its width.
    @ObservationIgnored public var place: (visit: Int, place: Place)?

    /// Which step stands where, as far below the top of the window; asked of the list that shows them.
    @ObservationIgnored public var stepInView: (() -> TranscriptRowPosition?)?

    private struct Opened {
        var lineId: Int
        /// Shown by itself, being drawn nowhere in the conversation.
        var alone: Message?
        /// Opened to show what a search or a link leads to, not by a press on a line.
        var isSought: Bool
        let isOnward: Bool
        let visit: Int
    }

    @ObservationIgnored private var opened: Opened?
    @ObservationIgnored private var visits = 0
    @ObservationIgnored private var transcript: Transcript?
    /// The newest message there was each time the session was seen to stand still, whether or not steps
    /// were open: what is said next starts a turn.
    @ObservationIgnored private var rests: [Int] = []
    @ObservationIgnored private var tally = GrowingTally()

    public init() {}

    // MARK: - From the transcript

    /// The session stands still, with `newestId` the newest message it has.
    public func noteRest(at newestId: Int) {
        if rests.last != newestId { rests.append(newestId) }
    }

    public func update(_ transcript: Transcript) {
        self.transcript = transcript
        refresh()
    }

    /// Shows what a search or a link leads to in the steps, where the conversation has no row for it: in
    /// those that are open when they hold it, otherwise in those of the line that folds it, or by itself
    /// where no line does. Returns `false` when it is in the conversation; steps opened for the last one
    /// then go, and any that cover it.
    @discardableResult
    public func reach(_ wanted: Target) -> Bool {
        guard let transcript else { return false }
        if let row = Self.row(for: wanted.messageId, in: transcript.rows) {
            guard case .line(let lineId, _) = row else {
                target = nil
                if covers || opened?.isSought == true { close() }
                return false
            }
            if !openLines.contains(lineId) { open(lineId, isSought: true) }
        } else {
            guard let message = transcript.loaded().last(where: { $0.id == wanted.messageId }),
                TranscriptStore.isDisplayable(message)
            else { return false }
            if opened?.alone?.id != message.id {
                open(message.id, isSought: true, alone: transcript.reading(message))
            }
        }
        target = (wanted, (target?.asked ?? 0) + 1)
        follow(false)
        return true
    }

    private static func row(for messageId: Int, in rows: [ConversationRow]) -> ConversationRow? {
        rows.first { row in
            switch row {
            case .message(let message): message.id == messageId
            case .line(_, let messages): messages.contains { $0.id == messageId }
            }
        }
    }

    // MARK: - From the reader

    /// A press on a line: its steps, or away with them where they are open already.
    public func press(_ lineId: Int) {
        if openLines.contains(lineId) { close() } else { open(lineId) }
    }

    public func open(_ lineId: Int) { open(lineId, isSought: false) }

    public func close() {
        opened = nil
        target = nil
        refresh()
    }

    /// The reader has come to the end of the steps, or left it. Steps that are being followed go on with
    /// the next turn by themselves once it has done something.
    public func follow(_ isFollowing: Bool) {
        guard isFollowing != self.isFollowing else { return }
        self.isFollowing = isFollowing
        if isFollowing { refresh() }
    }

    /// To the newest step, and on with it: the running work's steps where these are not.
    public func followLatest() {
        if let line = steps?.latestLine { return open(line) }
        follow(true)
        endAsked += 1
    }

    /// The steps were opened by a search or a link, and the reader stays with them.
    public func keep() { opened?.isSought = false }

    /// The full view with the step being read where it stands on the screen, until ``endLook()``. The
    /// steps are kept for the way back.
    public func showInPlace() {
        look = stepInView?() ?? steps?.content.entries.first.map { .init(messageId: $0.id, offset: 0) }
    }

    public func endLook() { if look != nil { look = nil } }

    // MARK: -

    private func open(_ lineId: Int, isSought: Bool, alone: Message? = nil) {
        visits += 1
        opened = Opened(
            lineId: lineId, alone: alone, isSought: isSought, isOnward: alone == nil && lineId == runningLine,
            visit: visits)
        if !isSought { target = nil }
        place = nil
        tally = GrowingTally()
        isFollowing = opened?.isOnward == true && !isSought
        refresh()
    }

    private var runningLine: Int? {
        guard let transcript, transcript.turn != .finished, transcript.isAtTail else { return nil }
        return StepsContent.runningLine(in: transcript.rows, loaded: transcript.loaded(), rests: rests)
    }

    private func refresh() {
        guard let transcript, var opened, var content = content(of: opened) else {
            self.opened = nil
            if steps != nil { steps = nil }
            if isOpen { isOpen = false }
            if !openLines.isEmpty { openLines = [] }
            return
        }
        var latest = opened.isOnward && !content.isEnded ? nil : runningLine
        if let next = latest, opened.isOnward, isFollowing {
            opened.lineId = next
            opened.isSought = false
            self.opened = opened
            tally = GrowingTally()
            content = self.content(of: opened) ?? content
            latest = nil
        }
        if opened.alone == nil, let first = content.lineIds.first, !transcript.rows.contains(where: { $0.id == first }),
            let next = content.lineIds.first(where: { id in transcript.rows.contains { $0.id == id } })
        {
            // The window was cut under a turn that is followed: on from the first of its lines still there.
            opened.lineId = next
            self.opened = opened
            content = self.content(of: opened) ?? content
        }
        let lines = transcript.rows.compactMap { row in if case .line(let id, _) = row { id } else { nil } }
        let first = content.lineIds.first.flatMap(lines.firstIndex(of:))
        let last = content.lineIds.last.flatMap(lines.firstIndex(of:))
        var summed = tally
        summed.count(content.entries, id: \.rowId) { if case .step(let message) = $0 { message } else { nil } }
        tally = summed
        steps = Steps(
            content: content, summary: summed.summary(with: content.length), visit: opened.visit,
            isOnward: opened.isOnward, isOpenEnded: !transcript.openEnded.isDisjoint(with: content.lineIds),
            live: opened.isOnward && !content.isEnded ? transcript.turn : nil,
            answer: content.lineIds.last.flatMap {
                StepsContent.answer(after: $0, in: transcript.rows, rests: rests)
            },
            previousLine: first.flatMap { $0 > 0 ? lines[$0 - 1] : nil },
            nextLine: last.flatMap { $0 + 1 < lines.count ? lines[$0 + 1] : nil }, latestLine: latest)
        let shown = Set(content.lineIds)
        if openLines != shown { openLines = shown }
        if !isOpen { isOpen = true }
    }

    /// The conversation can jump to a stretch that no longer holds the line: what is being read stays.
    private func content(of opened: Opened) -> StepsContent? {
        if let alone = opened.alone { return StepsContent(alone: alone) }
        let shown = steps?.visit == opened.visit ? steps?.content : nil
        if !opened.isOnward, let shown, let entry = shown.entries.last,
            case .line(_, let messages)? = transcript?.rows.first(where: { $0.id == shown.lineIds.first }),
            messages.count == shown.entries.count + (shown.length == nil ? 0 : 1),
            messages.last?.id == max(entry.id, shown.length?.id ?? 0)
        {
            // The same work as before, whatever has arrived elsewhere since.
            return shown
        }
        let found = transcript.flatMap {
            StepsContent(
                of: $0.rows, holding: opened.lineId, onward: opened.isOnward,
                loaded: opened.isOnward ? $0.loaded() : [], rests: rests)
        }
        return found ?? shown
    }
}
