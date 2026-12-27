import Foundation
import XCTest

@testable import PAIKit

/// The steps beside the conversation, by the web's cases (`useWorkSteps.test.tsx`).
@MainActor
final class WorkStepsTests: XCTestCase {

    // MARK: - A session whose messages arrive one state after the other

    private var state = WorkStepsState()
    private var folded: Conversation?

    override func setUp() async throws {
        state = WorkStepsState()
        folded = nil
    }

    private func message(
        _ id: Int, _ type: MessageType = .assistant, subtype: String? = nil, content: String? = nil,
        calls: [ToolCall]? = nil, hooks: HookSummary? = nil
    ) -> Message {
        Message(
            id: id, sessionId: "s", type: type, subtype: subtype, outboxId: nil, timestamp: "2026-01-01T00:00:00Z",
            content: content, thinking: nil, toolCalls: calls, toolResult: nil, hookSummary: hooks, tokens: nil,
            origin: nil, originMeta: nil, createdAt: nil)
    }
    private func said(_ id: Int) -> Message { message(id, .user, content: "Is the shed done?") }
    private func wrote(_ id: Int) -> Message { message(id, content: "Half **done**.") }
    private func call(_ id: Int) -> [ToolCall] {
        [ToolCall(id: "c\(id)", name: "Bash", input: ["command": .string("measure \(id)")])]
    }
    private func step(_ id: Int) -> Message { message(id, calls: call(id)) }
    private func took(_ id: Int) -> Message { message(id, .system, subtype: "duration", content: "47s") }

    private func now(_ messages: [Message], goesOn: Bool = true) {
        let conversation = Conversation(of: messages, continuing: folded)
        folded = conversation
        if !goesOn, let newest = messages.last { state.noteRest(at: newest.id) }
        state.update(
            WorkStepsState.Transcript(
                rows: conversation.rows, loaded: { messages }, turn: goesOn ? .running : .finished, isAtTail: true))
    }

    private func line(_ index: Int) -> Int {
        let lines = (folded?.rows ?? []).compactMap { row in if case .line(let id, _) = row { id } else { nil } }
        return lines[index]
    }

    /// The entries by id; what was written with a minus.
    private var shown: [Int]? { state.steps?.content.entries.map(\.rowId) }

    /// Opens the running line and scrolls up, so that nothing goes on by itself.
    private func pressRunning(_ index: Int = 0, following: Bool = false) {
        state.press(line(index))
        XCTAssertTrue(state.isFollowing)
        state.follow(following)
    }

    // MARK: - What a turn holds

    func testStepsOfTheRunningWorkGoOnUpToWhatIsSaidOnceItIsOver() async {
        now([said(1), step(2)])
        pressRunning()
        now([said(1), step(2), wrote(3), step(4)])
        let turn = [said(1), step(2), wrote(3), step(4), step(5), wrote(6)]
        now(turn)
        XCTAssertEqual(shown, [2, -3, 4, 5, -6])
        XCTAssertEqual(state.openLines, [line(0), line(1)])

        now(turn, goesOn: false)
        now(turn + [said(7)])
        XCTAssertEqual(shown, [2, -3, 4, 5, -6])
        XCTAssertNil(state.steps?.latestLine, "nothing to go on to before the next turn has done something")
        now(turn + [said(7), step(8)])
        XCTAssertEqual(shown, [2, -3, 4, 5, -6], "a reader who scrolled up keeps the finished turn")
        XCTAssertEqual(state.steps?.latestLine, line(2))
        let visit = state.steps?.visit

        // Back at the end: on to the next turn, in the same list.
        state.follow(true)
        XCTAssertEqual(shown, [8])
        XCTAssertEqual(state.steps?.visit, visit)
        XCTAssertNil(state.steps?.latestLine)
    }

    func testFollowedStepsGoOnWithTheNextTurnByThemselves() async {
        now([said(1), step(2)])
        pressRunning(following: true)
        now([said(1), step(2), wrote(3), took(4)], goesOn: false)
        now([said(1), step(2), wrote(3), took(4), said(5)])
        XCTAssertEqual(shown, [2, -3], "never an empty list")
        now([said(1), step(2), wrote(3), took(4), said(5), step(6), step(7)])
        XCTAssertEqual(shown, [6, 7])
        XCTAssertTrue(state.isFollowing)
        XCTAssertEqual(state.steps?.summary.steps, 2)
        now([said(1), step(2), wrote(3), took(4), said(5), step(6), step(7), step(8)])
        XCTAssertEqual(state.steps?.summary.steps, 3)
    }

    func testAMessageSentIntoTheRunningTurnIsPartOfIt() async {
        now([said(1), step(2)])
        pressRunning()
        now([said(1), step(2), said(3)])
        now([said(1), step(2), said(3), step(4), wrote(5)])
        XCTAssertEqual(shown, [2, -3, 4, -5])
        XCTAssertNil(state.steps?.latestLine)
        // Said after the last step, so that no line takes the length in.
        let turn = [said(1), step(2), said(3), step(4), said(5), wrote(6), took(7)]
        now(turn)
        XCTAssertEqual(state.steps?.content.isEnded, true)
        XCTAssertEqual(state.steps?.content.length?.id, 7)
        XCTAssertEqual(state.steps?.summary.seconds, 47)
        XCTAssertEqual(state.steps?.summary.steps, 2)
        XCTAssertEqual(state.steps?.ending, "Answered after 47 s")
        now(turn + [said(8), step(9)])
        XCTAssertEqual(shown, [2, -3, 4, -5, -6])
    }

    func testASessionThatStoodStillStartsAnotherTurnWithWhatIsSaidNext() async {
        now([said(1), step(2)])
        pressRunning()
        now([said(1), step(2)], goesOn: false)
        now([said(1), step(2), said(3), step(4)])
        XCTAssertEqual(shown, [2])
        XCTAssertEqual(state.steps?.latestLine, line(1))
    }

    func testATurnWithoutALengthEndsWhenTheSessionStandsStill() async {
        now([said(1), step(2)])
        pressRunning()
        let turn = [said(1), step(2), said(3), step(4), step(5), wrote(6)]
        now(turn)
        now(turn, goesOn: false)
        XCTAssertEqual(shown, [2, -3, 4, 5, -6])
        XCTAssertEqual(state.steps?.content.isEnded, true)
        XCTAssertEqual(state.steps?.ending, "Answered")
        now(turn + [step(7)])
        XCTAssertEqual(shown, [2, -3, 4, 5, -6], "it takes in nothing that starts later")
    }

    func testTurnsAreToldApartByAnAnswerAndByARestSeenBeforeTheStepsWereOpen() async {
        now([said(1), step(2)])
        pressRunning()
        let answered = [said(1), step(2), wrote(3), step(4), wrote(5)]
        now(answered + [said(6), step(7)])
        XCTAssertEqual(shown, [2, -3, 4, -5])
        XCTAssertEqual(state.steps?.latestLine, line(2))

        // A check that failed after the answer does not hide it.
        await reset()
        now([said(1), step(2)])
        pressRunning()
        let failed = message(
            6, .system, subtype: "hook",
            hooks: HookSummary(hookNames: ["spelling"], hasErrors: true, errors: ["late"], preventedContinuation: false)
        )
        now(answered + [failed, said(7), step(8)])
        XCTAssertEqual(shown, [2, -3, 4, -5, 6])

        await reset()
        now([said(1), step(2)], goesOn: false)
        now([said(1), step(2), said(3), step(4)])
        state.press(line(0))
        XCTAssertEqual(state.steps?.latestLine, line(1))
    }

    private func reset() async {
        state = WorkStepsState()
        folded = nil
    }

    func testTheAnswerTheWorkLedTo() async {
        let interrupt = message(8, .user, subtype: "interrupt")
        now(
            [
                said(1), step(2), said(3), step(4), wrote(5), said(6), step(7), interrupt, said(9), step(10), wrote(11),
            ], goesOn: false)
        let answers = (0...3).map { index -> Int? in
            state.open(line(index))
            return state.steps?.answer?.id
        }
        XCTAssertEqual(answers, [5, 5, nil, 11])
    }

    func testAReplyThatAlsoCallsAToolGivesItsCallAsAStepAndItsWordsAsWords() async {
        now([said(1), step(2)])
        pressRunning()
        now([said(1), step(2), message(3, content: "Now the door.", calls: call(3))])
        XCTAssertEqual(shown, [2, 3, -3])
        XCTAssertEqual(state.steps?.summary.steps, 2)
        XCTAssertNil(state.steps?.content.entries[1].message.content)
    }

    // MARK: - What is open

    func testStepsOfOlderWorkStayAndLeadToTheRunningWork() async {
        now([said(1), step(2), wrote(3), step(4)])
        state.press(line(0))
        XCTAssertFalse(state.isFollowing)
        now([said(1), step(2), wrote(3), step(4), step(5)])
        XCTAssertEqual(shown, [2])
        XCTAssertEqual(state.steps?.isOnward, false)
        XCTAssertNil(state.steps?.previousLine)
        XCTAssertEqual(state.steps?.nextLine, line(1))
        XCTAssertEqual(state.steps?.latestLine, line(1))

        state.followLatest()
        XCTAssertTrue(state.isFollowing)
        now([said(1), step(2), wrote(3), step(4), step(5), wrote(6), step(7)])
        XCTAssertEqual(shown, [4, 5, -6, 7])
        XCTAssertNil(state.steps?.latestLine)
    }

    func testSoughtStepsGoWithTheNextHitAndPressedOnesOnlyWhereTheyCoverIt() async {
        now([said(1), step(2), wrote(3), step(4), wrote(5)], goesOn: false)
        state.covers = false
        func seek(_ id: Int) -> Bool { state.reach(WorkStepsState.Target(messageId: id)) }
        XCTAssertTrue(seek(4))
        XCTAssertEqual(shown, [4])
        let (visit, asked) = (state.steps?.visit, state.target?.asked)
        XCTAssertTrue(seek(4))
        XCTAssertEqual(state.steps?.visit, visit, "another hit in the same steps: the same list")
        XCTAssertNotEqual(state.target?.asked, asked)
        XCTAssertFalse(seek(3))
        XCTAssertFalse(state.isOpen)

        state.press(line(0))
        XCTAssertFalse(seek(3))
        XCTAssertEqual(shown, [2])
        state.covers = true
        XCTAssertFalse(seek(3))
        XCTAssertNil(shown)
    }

    func testAMessageNoRowDrawsIsShownByItself() async {
        let passed = message(
            4, .system, subtype: "hook",
            hooks: HookSummary(hookNames: ["spelling"], hasErrors: false, errors: [], preventedContinuation: false))
        now([said(1), step(2), wrote(3), passed, said(5), wrote(6)], goesOn: false)
        XCTAssertTrue(state.reach(WorkStepsState.Target(messageId: 4)))
        XCTAssertEqual(shown, [4])
        XCTAssertEqual(state.openLines, [])
    }

    func testStepsStayWhenTheConversationJumpsAndCloseOnASecondPress() async {
        now([said(1), step(2), wrote(3)], goesOn: false)
        let first = line(0)
        state.press(first)
        folded = nil
        now([said(100), step(101), wrote(102)], goesOn: false)
        XCTAssertEqual(shown, [2])
        now([said(1), step(2), wrote(3)], goesOn: false)
        state.press(line(0))
        XCTAssertNil(shown)
        XCTAssertFalse(state.isOpen)
    }

    /// The transcript lets go of its oldest rows while somebody follows a long turn.
    func testAFollowedTurnGoesOnWhenItsStartIsNoLongerLoaded() async {
        let turn = [said(1), step(2), wrote(3), step(4), wrote(5), step(6)]
        now(Array(turn.prefix(2)))
        pressRunning(following: true)
        now(turn)
        XCTAssertEqual(shown, [2, -3, 4, -5, 6])
        folded = nil
        now(Array(turn.suffix(4)) + [step(7)])
        now(Array(turn.suffix(4)) + [step(7), step(8)])
        XCTAssertEqual(shown?.last, 8)
        XCTAssertTrue(state.isFollowing)
    }

    /// Older work is not gone through again with every message, and is again once it has changed.
    func testOlderWorkTakesInAPageJoinedToItsStart() async {
        now([step(12), step(13), wrote(14), said(15), step(16)])
        state.press(line(0))
        XCTAssertEqual(shown, [12, 13])
        now([said(10), step(11), step(12), step(13), wrote(14), said(15), step(16), step(17)])
        XCTAssertEqual(shown, [11, 12, 13])
        XCTAssertEqual(state.steps?.summary.steps, 3)
    }

    // MARK: - The stretch laid out

    func testAStretchGrowsWhereTheReaderIsAndHoldsWhatItHas() async {
        var ids = Array(1...5000)
        let start = RowStretch.atStart(of: ids)
        XCTAssertEqual(start.extent(in: ids), 0..<60)
        XCTAssertEqual(start.fitted(to: ids, nearTop: true, nearBottom: false, isFollowing: false), start)
        let more = start.fitted(to: ids, nearTop: false, nearBottom: true, isFollowing: false)
        XCTAssertEqual(more.extent(in: ids), 0..<120)

        let found = more.showing(3000, of: ids)
        XCTAssertEqual(found.extent(in: ids), 2969..<3029)
        XCTAssertEqual(found.showing(3010, of: ids), found)
        // An older page joins the list's start: the same rows.
        ids = Array(-99...5000)
        XCTAssertEqual(found.extent(in: ids), 3069..<3129)
        // Nor does a stretch at the start or the end take in what joins it there, thousands of rows maybe.
        XCTAssertEqual(start.extent(in: ids), 100..<160)
        XCTAssertEqual(RowStretch.atEnd(of: Array(1...3000)).extent(in: ids), 3040..<3100)

        var end = RowStretch.atEnd(of: ids)
        for next in 5001...5400 {
            ids.append(next)
            end = end.reachingEnd(of: ids)
                .fitted(to: ids, nearTop: false, nearBottom: true, isFollowing: true)
            XCTAssertEqual(end.extent(in: ids).upperBound, ids.count)
            XCTAssertLessThanOrEqual(end.extent(in: ids).count, 400)
        }
    }

    func testWhatWasWrittenIsShortAsWordsAndWholeOnceRevealed() async {
        let reply = message(
            3,
            content: "## Plan\n\nThe **frame** moved.\n\npai-file: /a/b.png\n\n" + String(repeating: "x ", count: 900))
        let short = TranscriptRowPlan.wroteCard(for: reply, isRevealed: false)
        XCTAssertTrue(short.blocks.plainText.hasPrefix("Plan The frame moved. x x"))
        XCTAssertTrue(short.preview.wasTrimmed)
        let whole = TranscriptRowPlan.wroteCard(for: reply, isRevealed: true)
        XCTAssertGreaterThan(whole.blocks.plainText.count, 1700)
        XCTAssertFalse(whole.preview.isBounded)
        let dictated = message(4, .user, content: VoiceRecordingResult.sttPrefix + "is it done")
        XCTAssertEqual(TranscriptRowPlan.wroteCard(for: dictated, isRevealed: false).blocks.plainText, "is it done")
    }
}
