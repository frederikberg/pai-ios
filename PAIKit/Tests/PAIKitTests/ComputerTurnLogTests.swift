import XCTest

@testable import PAIKit

/// The turn list, the controls and the client rules of Computer's turn mode. The list's vectors
/// are the same ones the web's reducer is held to, so the two clients cannot drift apart.
final class ComputerTurnLogTests: XCTestCase {
    private func summary(_ log: ComputerTurnLog) -> [String] {
        log.rows.map { row in
            let who: String =
                switch row.who {
                case .you: "you"
                case .computer: "computer"
                case .note: "note"
                }
            return "\(who) \(row.text) \(row.state)"
        }
    }

    // MARK: The shared vectors

    func testATakenTurnAndItsSpokenAnswer() {
        var log = ComputerTurnLog()
        log.sent(id: "a", text: "A")
        log.answered(id: "a", state: .taken)
        log.heard("A")
        log.said("S1")
        log.said("S2")
        log.listening()
        XCTAssertEqual(summary(log), ["you A sent", "computer S1 S2 done"])
        XCTAssertTrue(log.rows[0].heard)
    }

    func testTwoTurnsSentBeforeTheAnswerAreHeardAsOne() {
        var log = ComputerTurnLog()
        log.sent(id: "a", text: "A")
        log.sent(id: "b", text: "B")
        log.heard("A B")
        XCTAssertEqual(log.rows.count, 2, "Computer's merged turn must not add a third row")
        XCTAssertFalse(log.rows[0].heard)
        XCTAssertTrue(log.rows[1].heard)
    }

    func testAutoModeListsBothSidesAndACutAnswer() {
        var log = ComputerTurnLog()
        log.heard("X")
        log.said("S")
        log.stopped()
        XCTAssertEqual(summary(log), ["you X sent", "computer S stopped"])
    }

    func testARepeatedSentenceIsDroppedOnce() {
        var log = ComputerTurnLog()
        log.said("S")
        log.said("S")
        XCTAssertEqual(summary(log), ["computer S speaking"])
    }

    func testALateTurnLeavesTheListAndComesBack() {
        var log = ComputerTurnLog()
        log.sent(id: "a", text: "A")
        XCTAssertEqual(log.answered(id: "a", state: .late), "A")
        XCTAssertTrue(log.rows.isEmpty)
    }

    // MARK: Beyond the vectors

    /// A resend's answer can arrive after the first send was already confirmed; a confirmed turn
    /// never leaves the list again.
    func testAnAnswerToAConfirmedTurnChangesNothing() {
        var log = ComputerTurnLog()
        log.sent(id: "a", text: "A")
        log.answered(id: "a", state: .taken)
        XCTAssertNil(log.answered(id: "a", state: .rejected))
        XCTAssertEqual(summary(log), ["you A sent"])
    }

    func testANewAnswerStartsAfterHisNextTurn() {
        var log = ComputerTurnLog()
        log.said("First answer.")
        log.listening()
        log.heard("Again")
        log.said("First answer.")
        XCTAssertEqual(
            summary(log), ["computer First answer. done", "you Again sent", "computer First answer. speaking"])
    }

    func testAFreshBusAfterTurnsSaysANewConversationBegan() {
        var log = ComputerTurnLog()
        log.ready(resumed: false)
        XCTAssertTrue(log.rows.isEmpty, "a call's first ready is no new conversation")
        log.heard("X")
        log.ready(resumed: true)
        log.ready(resumed: false)
        log.ready(resumed: false)
        XCTAssertEqual(
            summary(log), ["you X sent", "note \(ComputerTurnLog.newConversationNote) note"],
            "two fresh buses with nothing between them are one new conversation")
    }

    /// After a drop longer than the server keeps a bus, his unconfirmed turn is sent again and
    /// heard on the fresh bus, past the note that says so: one row of his, not two.
    func testHisResentTurnIsMarkedOnceAfterALongDrop() {
        var log = ComputerTurnLog()
        log.sent(id: "a", text: "A")
        log.ready(resumed: false)
        log.answered(id: "a", state: .taken)
        log.heard("A")
        log.said("S")
        XCTAssertEqual(
            summary(log), ["you A sent", "note \(ComputerTurnLog.newConversationNote) note", "computer S speaking"])
    }

    /// An earlier answer landing between his resent turn and its `heard` frame is no reason to
    /// show the turn twice.
    func testHisResentTurnIsMarkedOnceWhenAnEarlierAnswerLandsBeforeItsHeardFrame() {
        var log = ComputerTurnLog()
        log.sent(id: "a", text: "A")
        log.said("S0")
        log.answered(id: "a", state: .taken)
        log.heard("A")
        XCTAssertEqual(summary(log), ["you A sent", "computer S0 speaking"])
    }

    /// A turn Computer took that was not sent from here is still added, after an answer.
    func testATurnNotSentFromHereIsAddedAfterAnAnswer() {
        var log = ComputerTurnLog()
        log.sent(id: "a", text: "A")
        log.answered(id: "a", state: .taken)
        log.heard("A")
        log.said("S")
        log.listening()
        log.heard("X")
        XCTAssertEqual(summary(log), ["you A sent", "computer S done", "you X sent"])
    }

    /// A drop while Computer speaks ends that answer where it was cut and says words may be
    /// missing; what it says after the drop is an answer of its own.
    func testADropSplitsTheAnswerItCutWithANote() {
        var log = ComputerTurnLog()
        log.said("S1")
        log.dropped()
        log.dropped()
        log.ready(resumed: true)
        log.said("S5")
        log.listening()
        log.ready(resumed: false)
        XCTAssertEqual(
            summary(log),
            [
                "computer S1 done", "note \(ComputerTurnLog.dropNote) note", "computer S5 done",
                "note \(ComputerTurnLog.newConversationNote) note",
            ])

        var long = ComputerTurnLog()
        long.said("S1")
        long.dropped()
        long.ready(resumed: false)
        XCTAssertEqual(
            summary(long).last, "note \(ComputerTurnLog.newConversationNote) note",
            "a drop that outlived the bus also says the conversation is new")
    }

    func testTheCallEndingTakesBackEveryUnconfirmedTurnOldestFirst() {
        var log = ComputerTurnLog()
        log.sent(id: "a", text: "A")
        log.sent(id: "b", text: "B")
        log.answered(id: "a", state: .taken)
        log.sent(id: "c", text: "C")
        XCTAssertEqual(log.removeUnconfirmed(), ["B", "C"])
        XCTAssertEqual(summary(log), ["you A sent"])
        XCTAssertEqual(ComputerTurnRules.field(returning: ["B", "C"], to: "typed"), "B\nC\ntyped")
        XCTAssertEqual(ComputerTurnRules.field(returning: ["B"], to: ""), "B")
    }

    // MARK: Rules

    func testTextTurnsOnlyInTurnModeWithComputerHoldingTheBus() {
        XCTAssertTrue(ComputerTurnRules.textTurns(mode: .turn, busOwner: .computer))
        XCTAssertFalse(ComputerTurnRules.textTurns(mode: .turn, busOwner: .call))
        XCTAssertFalse(ComputerTurnRules.textTurns(mode: .auto, busOwner: .computer))
    }

    func testSendTakesTheBareWordsAndRefusesWhatTheServerWould() {
        XCTAssertEqual(ComputerTurnRules.sendCheck(field: "stt-rec: hello there\n"), .send("hello there"))
        XCTAssertEqual(ComputerTurnRules.sendCheck(field: "  stt-rec: \n"), .empty)
        // Counted as the server counts, in Unicode scalars: one emoji with a skin tone is two.
        XCTAssertEqual(ComputerTurnRules.sendCheck(field: String(repeating: "a", count: 20_000)).isSend, true)
        XCTAssertEqual(ComputerTurnRules.sendCheck(field: String(repeating: "a", count: 20_001)), .tooLong)
        XCTAssertEqual(ComputerTurnRules.sendCheck(field: String(repeating: "👍🏽", count: 10_001)), .tooLong)
    }

    func testAFailedTurnGoesAgainAfterTwoFiveThenTenSeconds() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        var outbox = ComputerTurnOutbox()
        outbox.add(id: "a", text: "A", pressedAt: t0)
        XCTAssertEqual(outbox.due(at: t0).map(\.id), ["a"], "a turn never sent is due at once")
        outbox.noteSent(id: "a", at: t0)
        XCTAssertTrue(outbox.due(at: t0.addingTimeInterval(4.9)).isEmpty)
        XCTAssertEqual(outbox.due(at: t0.addingTimeInterval(5)).map(\.id), ["a"], "no answer within 5 s")

        var last = t0
        for delay in [2.0, 5, 10, 10] {
            outbox.answered(id: "a", state: .failed, at: last)
            XCTAssertTrue(outbox.due(at: last.addingTimeInterval(delay - 0.1)).isEmpty)
            XCTAssertEqual(outbox.due(at: last.addingTimeInterval(delay)).map(\.id), ["a"])
            last = last.addingTimeInterval(delay)
        }
        outbox.answered(id: "a", state: .taken, at: last)
        XCTAssertTrue(outbox.isEmpty)
    }

    func testTheTimingLineSaysWhereTheTimeWent() {
        let press = Date(timeIntervalSince1970: 1_000)
        var timing = ComputerTurnTiming(id: "0123456789abcdef", pressedAt: press)
        timing.sentAt = press.addingTimeInterval(0.42)
        timing.takenAt = press.addingTimeInterval(0.5)
        XCTAssertEqual(
            timing.logLine, "turn 01234567 stop_ms=420 sent_to_taken_ms=80 taken_to_first_audio_ms=-")
    }

    func testAVoiceTurnPausesAfterThreeMinutesWithoutANewWord() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        var clock = ComputerTurnPauseClock()
        clock.begin(text: "", at: t0)
        XCTAssertFalse(clock.observe(text: "stt-rec: hi", at: t0.addingTimeInterval(100)))
        XCTAssertFalse(clock.observe(text: "stt-rec: hi", at: t0.addingTimeInterval(279)))
        XCTAssertTrue(clock.observe(text: "stt-rec: hi", at: t0.addingTimeInterval(281)))
        clock.end()
        XCTAssertFalse(clock.observe(text: "stt-rec: hi", at: t0.addingTimeInterval(999)))
    }

    /// The recorder reports a take idle before its own stop returns. A take this phone is
    /// stopping (Type, the switch to Auto) must not read as one that died, which would close his
    /// turn and keep the microphone shut; a take that really stopped by itself still does.
    func testATakeBeingStoppedIsNotOneThatEndedOnItsOwn() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        var watch = ComputerTurnTakeWatch()
        watch.opened(text: "", at: t0)
        watch.stopping()
        XCTAssertEqual(
            watch.observe(recording: false, sendQueued: false, text: "", at: t0.addingTimeInterval(1)), .keep)
        watch.stopped()
        XCTAssertEqual(
            watch.observe(recording: false, sendQueued: false, text: "", at: t0.addingTimeInterval(2)), .keep)

        watch.opened(text: "", at: t0)
        XCTAssertEqual(
            watch.observe(recording: false, sendQueued: false, text: "", at: t0.addingTimeInterval(1)), .endedOnItsOwn)
        XCTAssertEqual(
            watch.observe(recording: false, sendQueued: false, text: "", at: t0.addingTimeInterval(2)), .keep,
            "a take that ended is reported once")

        watch.opened(text: "stt-rec: hi", at: t0)
        XCTAssertEqual(
            watch.observe(recording: true, sendQueued: false, text: "stt-rec: hi", at: t0.addingTimeInterval(181)),
            .pause)
    }

    func testTheMicrophoneWaitsForComputerToStayQuiet() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        var debounce = ComputerListenDebounce()
        XCTAssertFalse(debounce.update(quiet: true, at: t0))
        XCTAssertFalse(debounce.update(quiet: true, at: t0.addingTimeInterval(0.3)))
        XCTAssertFalse(debounce.update(quiet: false, at: t0.addingTimeInterval(0.35)))
        XCTAssertFalse(debounce.update(quiet: true, at: t0.addingTimeInterval(0.6)))
        XCTAssertTrue(debounce.update(quiet: true, at: t0.addingTimeInterval(1.1)))
    }

    // MARK: Controls

    private func screen(
        connection: ComputerCallConnectionState = .active, phase: String = "listening", audible: Bool = false,
        take: ComputerTurnScreen.Take = .none, queued: Bool = false, paused: ComputerTurnPause? = nil,
        input: ComputerTurnInput = .voice, field: String = ""
    ) -> ComputerTurnScreen {
        .make(
            .init(
                connection: connection, phase: phase, computerAudible: audible, take: take, sendQueued: queued,
                paused: paused, input: input, fieldText: field))
    }

    func testTheControlsFollowTheTable() {
        let open = screen(take: .recording(seconds: 42), field: "stt-rec: hi")
        XCTAssertEqual(open.left, .type)
        XCTAssertEqual(open.primary, .send)
        XCTAssertEqual(open.status, "Listening · 0:42")
        XCTAssertFalse(open.fieldEditable)

        let typingEmpty = screen(input: .type)
        XCTAssertEqual(typingEmpty.left, .speak)
        XCTAssertFalse(typingEmpty.primaryEnabled)
        XCTAssertTrue(screen(input: .type, field: "hello").primaryEnabled)
        XCTAssertEqual(screen(paused: .stopped, field: "x").left, .speak)
        XCTAssertNotEqual(
            screen(paused: .stopped).status, screen(paused: .afterSilence).status,
            "only the three-minute rule says three minutes")

        let finishing = screen(take: .finishing, queued: true, field: "stt-rec: hi")
        XCTAssertEqual(finishing.primary, .sendingWhenWordsArrive)
        XCTAssertTrue(finishing.primaryEnabled, "a second press cancels the queued send")
        XCTAssertFalse(finishing.leftEnabled)

        let thinking = screen(phase: "generating", field: "more")
        XCTAssertEqual(thinking.primary, .stop)
        XCTAssertTrue(thinking.sendBesideStop)
        XCTAssertFalse(screen(audible: true).sendBesideStop)
        XCTAssertEqual(screen(phase: "generating", input: .type).left, .speak)

        let down = screen(connection: .reconnecting, field: "kept")
        XCTAssertFalse(down.leftEnabled)
        XCTAssertFalse(down.primaryEnabled)
        XCTAssertTrue(down.fieldEditable)
    }

    func testAFieldOverTheLimitCannotBeSentAndSaysWhy() {
        let long = screen(input: .type, field: String(repeating: "a", count: 20_001))
        XCTAssertFalse(long.primaryEnabled)
        XCTAssertEqual(long.fieldWarning, "Too long for one turn (20 000 characters)")
    }
}

extension ComputerTurnRules.SendCheck {
    fileprivate var isSend: Bool {
        if case .send = self { return true }
        return false
    }
}
