import XCTest

@testable import PAIKit

/// Decisions drawn inside replies: which lines are markers, what each place shows, and the room a card takes in its row.
final class InlineDecisionsTests: XCTestCase {

    // MARK: - Fixtures

    private func message(
        _ id: Int, _ type: MessageType, subtype: String? = nil, at time: String, content: String? = nil
    ) -> Message {
        Message(
            id: id, sessionId: "s", type: type, subtype: subtype, outboxId: nil,
            timestamp: "2026-11-08T\(time)Z", content: content, thinking: nil, toolCalls: nil, toolResult: nil,
            hookSummary: nil, tokens: nil, origin: nil, originMeta: nil, createdAt: nil)
    }

    private func decision(
        _ number: Int, createdAt time: String = "10:00:00", state: DecisionState = .open, answer: String? = nil
    ) -> Decision {
        Decision(
            id: "d\(number)", sessionId: "s", number: number, title: "Title \(number)", recommendation: "yes",
            state: state, answer: answer, createdAt: "2026-11-08T\(time).123456+00:00", updatedAt: "u\(number)")
    }

    // MARK: - Marker grammar

    func testOnlyAWholeLineOutsideAFenceIsAMarker() {
        let reply = """
            Intro line
            {{D1}}
            ```
            {{D2}}
            ```
                {{D3}}
             {{D4}} \t
            not {{D5}}
            ~~~~
            {{D6}}
            ~~~
            {{D7}}
            ~~~~
            {{D8}}
            """
        XCTAssertEqual(DecisionMarkers.embeddedNumbers(in: reply), [1, 4, 8])
        XCTAssertEqual(DecisionMarkers.split(reply).prefix(2), [.markdown("Intro line"), .decision(1)])
    }

    func testASuggestionMarkerIsReadAndDrawsNoDecision() {
        let reply = "Intro\n{{S5}}\n{{D2}}\nnot {{S6}}"
        XCTAssertEqual(
            DecisionMarkers.split(reply),
            [.markdown("Intro"), .suggestion(5), .decision(2), .markdown("not {{S6}}")])
        XCTAssertEqual(DecisionMarkers.embeddedNumbers(in: reply), [2])
        XCTAssertEqual(DecisionMarkers.withoutMarkers(reply), "Intro\nnot {{S6}}")
    }

    // MARK: - Decision blocks

    /// A block is found by its place among the reply's blocks, those that made no card counted, and
    /// one inside a fence stays code.
    func testDecisionBlocksCountInReadingOrderAndAFencedOneIsCode() {
        let reply = """
            Intro
            > [!decision] First {blocks}
            > body one
            Between
            ```
            > [!decision] Shown as code
            ```
            > [!decision]- Second
            > body two

            {{D4}}
            """
        let segments = DecisionMarkers.split(reply)
        let blocks = segments.compactMap { segment -> (Int, String)? in
            if case .block(let position, let text) = segment { (position, text) } else { nil }
        }
        XCTAssertEqual(blocks.map(\.0), [0, 1])
        XCTAssertEqual(blocks[1].1, "> [!decision]- Second\n> body two")
        XCTAssertTrue(segments.contains(.decision(4)))
        XCTAssertEqual(
            DecisionMarkers.places(in: reply).map(\.key),
            [DecisionMarkers.blockKey(position: 0), DecisionMarkers.blockKey(position: 1), 4])
        XCTAssertEqual(DecisionMarkers.readBlock(blocks[0].1).title, "First")
        XCTAssertEqual(DecisionMarkers.readBlock(blocks[0].1).body, "body one")
        // Neither the Listen text nor a notification carries a block.
        XCTAssertEqual(DecisionMarkers.withoutMarkers("A\n> [!decision] T\n> b\nB"), "A\nB")
    }

    func testABlockDrawsTheCardMadeFromItElseItsOwnText() {
        var made = decision(3)
        made = Decision(
            id: "d3", sessionId: "s", number: 3, title: "Title 3", recommendation: "yes", updatedAt: "u3",
            messageId: 50, messagePosition: 1)
        let context = InlineDecisionContext(mayDecide: true, listed: [made])
        let text = "> [!decision] Ship it\n> why"

        if case .open(let open) = context.display(ofBlock: text, position: 1, inMessage: 50) {
            XCTAssertEqual(open.decision.number, 3)
        } else {
            XCTFail("the card made from the block")
        }
        for (position, message, listed) in [(0, 50, true), (1, 51, true), (1, 50, false)] {
            let place = InlineDecisionContext(mayDecide: true, listed: listed ? [made] : nil)
            XCTAssertEqual(
                place.display(ofBlock: text, position: position, inMessage: message),
                .blockText(title: "Ship it", body: "why"))
        }
        XCTAssertEqual(
            InlineDecisionContext(mayDecide: false, listed: nil).display(ofBlock: text, position: 1, inMessage: 50),
            .blockText(title: "Ship it", body: "why"))
    }

    // MARK: - What a place shows

    func testAPlaceShowsTheMarkerToAGuestNothingUntilReadAndTheDecisionOnceRead() {
        let listed = [
            decision(1, state: .answered, answer: "no"), decision(2, state: .withdrawn), decision(3),
        ]
        XCTAssertEqual(InlineDecisionContext(mayDecide: false, listed: listed).display(for: 3), .marker(number: 3))
        XCTAssertEqual(InlineDecisionContext(mayDecide: true, listed: nil).display(for: 3), .loading)

        let context = InlineDecisionContext(mayDecide: true, listed: listed, draftAnswers: [3: "yes", 1: "late"])
        XCTAssertEqual(context.display(for: 9), .marker(number: 9))
        XCTAssertEqual(
            context.display(for: 1), .resolved(number: 1, title: "Title 1", outcome: "answered: no", answered: true),
            "a line for a decision already answered changes nothing")
        XCTAssertEqual(
            context.display(for: 2), .resolved(number: 2, title: "Title 2", outcome: "withdrawn", answered: false))
        guard case .open(let open) = context.display(for: 3) else { return XCTFail("D3 is open") }
        XCTAssertEqual(open.inMessage, "yes")
    }

    /// A resolved decision stays one line until the reader opens it; opened, it shows the whole
    /// decision and its row makes room for it. Each decision opens on its own.
    func testAResolvedDecisionTheReaderOpenedShowsItsWholeCard() throws {
        let answered = decision(1, state: .answered, answer: "no")
        let listed = [answered, decision(2, state: .withdrawn)]
        let context = InlineDecisionContext(mayDecide: true, listed: listed, reopened: [1])
        XCTAssertEqual(context.display(for: 1), .reopened(answered))
        XCTAssertEqual(
            context.display(for: 2), .resolved(number: 2, title: "Title 2", outcome: "withdrawn", answered: false))

        let line = try XCTUnwrap(
            cards(
                "{{D1}}", displays: [1: .resolved(number: 1, title: "Title 1", outcome: "answered: no", answered: true)]
            )
            .first)
        let opened = try XCTUnwrap(cards("{{D1}}", displays: [1: .reopened(answered)]).first)
        XCTAssertGreaterThan(opened.height, line.height)
    }

    // MARK: - The room a card takes

    private let environment = MeasurementEnvironment(sizeCategoryToken: "")
    private let metrics = MessageLayoutMetrics(
        blockSpacing: 4, activityLineHeight: 17, proseLineHeight: 21, trailerLineHeight: 15)

    private func cards(
        _ content: String, displays: [Int: InlineDecisionDisplay] = [:]
    ) -> [MeasuredCard] {
        TranscriptRowLayout.measure(
            for: message(1, .assistant, at: "10:00:00", content: content), width: 400, environment: environment,
            isRevealed: { _ in true }, measurer: StubBlockMeasurer(), cache: BlockHeightCache(), metrics: metrics,
            decisionDisplays: displays)
    }

    /// Until the session's decisions are read a marker draws nothing, and its row is exactly the
    /// reply without that line: no gap where the card will be.
    func testAMarkerNotReadYetTakesNoRoom() {
        let waiting = cards("Para one.\n{{D3}}\n\nPara two.", displays: [3: .loading])
        let without = cards("Para one.\n\nPara two.")
        XCTAssertEqual(waiting.first?.height, without.first?.height)
        XCTAssertEqual(waiting.first?.blockOffsets, without.first?.blockOffsets)
    }

    /// An open card pushes everything after it down by its own height and one gap — what a
    /// search landing in the paragraph below it scrolls by.
    func testABlockAfterACardMovesDownByTheCard() throws {
        let open = InlineDecisionDisplay.open(
            InlineOpenDecision(decision: decision(3), inMessage: nil))
        let waiting = try XCTUnwrap(cards("Para one.\n{{D3}}\n\nPara two.", displays: [3: .loading]).first)
        let drawn = try XCTUnwrap(cards("Para one.\n{{D3}}\n\nPara two.", displays: [3: open]).first)
        let card = try XCTUnwrap(drawn.decisions.first)

        XCTAssertGreaterThan(card.measured.height, 0)
        XCTAssertEqual(card.offset, waiting.blockOffsets[1], accuracy: 0.001, "where the next paragraph began")
        XCTAssertEqual(drawn.blockOffsets[1], waiting.blockOffsets[1] + card.measured.height + 4, accuracy: 0.001)
        XCTAssertEqual(drawn.height, waiting.height + card.measured.height + 4, accuracy: 0.001)
    }

    /// The search index plans a row without decision displays; a row drawn with them must still
    /// have the same blocks at the same indices, or a hit would land on the wrong text.
    func testDrawingTheDecisionsLeavesTheReplysBlocksWhereTheSearchIndexPlansThem() throws {
        let reply = "Para one.\n{{D3}}\n\nPara two."
        let planned = TranscriptRowPlan.cards(for: message(1, .assistant, at: "10:00:00", content: reply)) { _ in true }
        let drawn = try XCTUnwrap(cards(reply, displays: [3: .loading]).first)
        XCTAssertEqual(planned.count, 1)
        XCTAssertEqual(drawn.plan.blocks, planned[0].blocks)
        XCTAssertEqual(drawn.plan.decisionSlots.map(\.number), [3])
    }
}
