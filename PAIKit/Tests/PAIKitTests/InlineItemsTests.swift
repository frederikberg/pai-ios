import XCTest

@testable import PAIKit

/// Open items drawn inside replies: which lines are markers, what each place shows, where its live
/// state comes from, and the room a card takes in its row.
final class InlineItemsTests: XCTestCase {

    // MARK: - Fixtures

    private func message(_ id: Int, content: String) -> Message {
        Message(
            id: id, sessionId: "s", type: .assistant, subtype: nil, outboxId: nil,
            timestamp: "2026-11-08T10:00:00Z", content: content, thinking: nil, toolCalls: nil, toolResult: nil,
            hookSummary: nil, tokens: nil, origin: nil, originMeta: nil, createdAt: nil)
    }

    private func item(
        _ label: String, session: String = "s", state: OpenItemState = .open, pick: String? = nil,
        answer: String? = nil, messageId: Int? = nil, messagePosition: Int? = nil
    ) -> OpenItem {
        OpenItem(
            id: "id-\(label)", kind: label.hasPrefix("S") ? .act : .decision, label: label,
            number: Int(label.dropFirst()), title: "Title \(label)", recommendation: "yes", options: ["yes", "no"],
            state: state, answer: answer, pick: pick, owner: OpenItemOwner(kind: .session, sessionId: session),
            messageId: messageId, messagePosition: messagePosition)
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
             {{S4}} \t
            not {{D5}}
            ~~~~
            {{D6}}
            ~~~
            {{D7}}
            ~~~~
            {{D8}}
            """
        XCTAssertEqual(
            DecisionMarkers.places(in: reply).map(\.place), [.decision(1), .suggestion(4), .decision(8)])
        XCTAssertEqual(DecisionMarkers.withoutMarkers("Intro\n{{S5}}\nnot {{S6}}"), "Intro\nnot {{S6}}")
    }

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
        let places = DecisionMarkers.places(in: reply)
        XCTAssertEqual(places.map(\.place), [.block(position: 0), .block(position: 1), .decision(4)])
        XCTAssertEqual(places[1].blockText, "> [!decision]- Second\n> body two")
        XCTAssertEqual(DecisionMarkers.readBlock(places[0].blockText ?? "").title, "First")
        XCTAssertEqual(DecisionMarkers.readBlock(places[0].blockText ?? "").body, "body one")
    }

    // MARK: - What a place shows

    /// A suggestion and a decision can share a number; each marker draws its own kind.
    func testASuggestionMarkerDrawsTheSuggestionNotTheDecisionOfItsNumber() {
        let context = InlineItemContext(mayDecide: true, listed: [item("D4"), item("S4")])
        guard case .open(let suggestion) = context.display(for: .suggestion(4), blockText: nil, inMessage: 1) else {
            return XCTFail("S4 is an open card")
        }
        XCTAssertEqual(suggestion.item.kind, .act)
        XCTAssertEqual(context.display(for: .suggestion(9), blockText: nil, inMessage: 1), .marker("{{S9}}"))
    }

    func testAPlaceShowsTheMarkerWithoutAccessNothingUntilReadAndTheItemOnceRead() {
        let listed = [item("D1", state: .answered, answer: "no"), item("D3", pick: "yes")]
        XCTAssertEqual(
            InlineItemContext(mayDecide: false, listed: listed).display(
                for: .decision(3), blockText: nil, inMessage: 1),
            .marker("{{D3}}"))
        XCTAssertEqual(
            InlineItemContext(mayDecide: true, listed: nil).display(for: .decision(3), blockText: nil, inMessage: 1),
            .loading)

        let context = InlineItemContext(mayDecide: true, listed: listed, draft: "D3: yes\n", reopened: ["id-D1"])
        XCTAssertEqual(context.display(for: .decision(1), blockText: nil, inMessage: 1), .reopened(listed[0]))
        guard case .open(let open) = context.display(for: .decision(3), blockText: nil, inMessage: 1) else {
            return XCTFail("D3 is open")
        }
        XCTAssertEqual(open.draftState, .inMessage, "the pick on the server is the line in the draft")
    }

    func testABlockDrawsTheCardMadeFromItElseItsOwnText() {
        let made = item("D3", messageId: 50, messagePosition: 1)
        let text = "> [!decision] Ship it\n> why"
        let context = InlineItemContext(mayDecide: true, listed: [made])
        guard case .open(let open) = context.display(for: .block(position: 1), blockText: text, inMessage: 50) else {
            return XCTFail("the card made from the block")
        }
        XCTAssertEqual(open.item.id, made.id)
        XCTAssertEqual(
            context.display(for: .block(position: 1), blockText: text, inMessage: 51),
            .blockText(title: "Ship it", body: "why"))
    }

    // MARK: - One live state

    /// A pick made anywhere lands in the open list; the reply's card must show it before the
    /// session's listing is read again, and an item asked since the last read shows too.
    func testTheOpenListsLiveStateLaysOverTheSessionListing() {
        let listed = [item("D1", state: .answered), item("D3"), item("D5")]
        let live = [item("D3", pick: "no"), item("D5", session: "other"), item("D7"), item("D9", session: "other")]
        let merged = SessionItemsStore.merged(listed: listed, live: live, sessionId: "s")
        XCTAssertEqual(merged.map(\.label), ["D1", "D3", "D5", "D7"])
        XCTAssertEqual(merged[1].pick, "no")
        XCTAssertEqual(merged[2].owner.sessionId, "s", "an item moved away keeps its line until the next read")
    }

    // MARK: - The room a card takes

    private let environment = MeasurementEnvironment(sizeCategoryToken: "")
    private let metrics = MessageLayoutMetrics(
        blockSpacing: 4, activityLineHeight: 17, proseLineHeight: 21, trailerLineHeight: 15)

    private func cards(_ content: String, displays: [OpenItemPlace: InlineItemDisplay] = [:]) -> [MeasuredCard] {
        TranscriptRowLayout.measure(
            for: message(1, content: content), width: 400, environment: environment, isRevealed: { _ in true },
            measurer: StubBlockMeasurer(), cache: BlockHeightCache(), metrics: metrics, itemDisplays: displays)
    }

    /// Until the session's items are read a marker draws nothing, and its row is exactly the reply
    /// without that line: no gap where the card will be.
    func testAMarkerNotReadYetTakesNoRoom() {
        let waiting = cards("Para one.\n{{S3}}\n\nPara two.", displays: [.suggestion(3): .loading])
        let without = cards("Para one.\n\nPara two.")
        XCTAssertEqual(waiting.first?.height, without.first?.height)
        XCTAssertEqual(waiting.first?.blockOffsets, without.first?.blockOffsets)
    }

    /// A suggestion's card pushes everything after it down by its own height and one gap — what a
    /// search landing in the paragraph below it scrolls by.
    func testABlockAfterASuggestionCardMovesDownByTheCard() throws {
        let open = InlineItemDisplay.open(InlineOpenItem(item: item("S3"), draftState: .none))
        let reply = "Para one.\n{{S3}}\n\nPara two."
        let waiting = try XCTUnwrap(cards(reply, displays: [.suggestion(3): .loading]).first)
        let drawn = try XCTUnwrap(cards(reply, displays: [.suggestion(3): open]).first)
        let card = try XCTUnwrap(drawn.openItems.first)

        XCTAssertGreaterThan(card.measured.height, 0)
        XCTAssertEqual(card.offset, waiting.blockOffsets[1], accuracy: 0.001, "where the next paragraph began")
        XCTAssertEqual(drawn.blockOffsets[1], waiting.blockOffsets[1] + card.measured.height + 4, accuracy: 0.001)
        XCTAssertEqual(drawn.height, waiting.height + card.measured.height + 4, accuracy: 0.001)
    }

    /// A pick changes the status line under the answers; the row has to make room for it, or the
    /// card is drawn taller than its cell.
    func testAPickGrowsTheCardByItsStatusLine() throws {
        let plain = InlineItemDisplay.open(InlineOpenItem(item: item("D3"), draftState: .none))
        let picked = InlineItemDisplay.open(InlineOpenItem(item: item("D3", pick: "yes"), draftState: .none))
        let before = try XCTUnwrap(cards("{{D3}}", displays: [.decision(3): plain]).first?.openItems.first)
        let after = try XCTUnwrap(cards("{{D3}}", displays: [.decision(3): picked]).first?.openItems.first)
        XCTAssertEqual(after.measured.height, before.measured.height + 15 + 8, accuracy: 0.001)
    }

    /// A free item inside a reply has Transfer like the web's card, so its row has room for the
    /// extra button; an item of a report moves with the report and has none.
    func testAFreeItemInAReplyMakesRoomForTransfer() throws {
        func measured(_ report: OpenItemReport?) throws -> Double {
            let one = OpenItem(
                id: "i", kind: .decision, label: "D3", number: 3, title: "Q", options: ["a"], report: report)
            let display = InlineItemDisplay.open(InlineOpenItem(item: one, draftState: .none))
            return try XCTUnwrap(cards("{{D3}}", displays: [.decision(3): display]).first?.openItems.first).measured
                .height
        }
        let free = try measured(nil)
        let inReport = try measured(OpenItemReport(id: "r", title: "R"))
        XCTAssertGreaterThan(free, inReport)
        XCTAssertEqual(
            InlineItemLayout.answers(OpenItem(id: "i", title: "Q", options: ["a"]), offersTransfer: true).last,
            .transfer)
    }

    /// The search index plans a row without displays; a row drawn with them must still have the
    /// same blocks at the same indices, or a hit would land on the wrong text.
    func testDrawingTheItemsLeavesTheReplysBlocksWhereTheSearchIndexPlansThem() throws {
        let reply = "Para one.\n{{D3}}\n{{S4}}\n\nPara two."
        let planned = TranscriptRowPlan.cards(for: message(1, content: reply)) { _ in true }
        let drawn = try XCTUnwrap(cards(reply, displays: [.decision(3): .loading]).first)
        XCTAssertEqual(planned.count, 1)
        XCTAssertEqual(drawn.plan.blocks, planned[0].blocks)
        XCTAssertEqual(drawn.plan.openItemSlots.map(\.place), [.decision(3), .suggestion(4)])
    }
}
