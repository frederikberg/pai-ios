import XCTest

@testable import PAIKit

/// What the open-items surfaces derive from items and a draft, and the pick write racing itself.
@MainActor
final class OpenItemsTests: XCTestCase {

    private func item(
        _ label: String, pick: String? = nil, report: String? = nil, session: String? = "s1",
        state: OpenItemState = .open, created: String = "2026-12-01T10:00:00+00:00", options: [String] = ["yes", "no"]
    ) -> OpenItem {
        let kind: OpenItemKind = label.hasPrefix("S") ? .act : .decision
        return OpenItem(
            id: "id-\(label)", kind: kind, label: label, number: Int(label.dropFirst()), title: "Title \(label)",
            recommendation: "yes", options: options, state: state, pick: pick,
            owner: session.map { OpenItemOwner(kind: .session, sessionId: $0) } ?? OpenItemOwner(kind: .new),
            report: report.map { OpenItemReport(id: $0, title: "Report \($0)", createdAt: created) },
            createdAt: created)
    }

    func testAPickMatchesItsOptionWhateverTheCase() {
        let picked = item("S1", pick: " YES ")
        XCTAssertTrue(picked.isPicked("yes"))
        XCTAssertNil(picked.ownWords)
        XCTAssertEqual(item("S2", pick: "maybe").ownWords, "maybe")
        XCTAssertNil(item("S3").ownWords)
    }

    // MARK: Add to message

    func testAddToMessageWritesEachPickOnceAndRewritesALineHandEdited() {
        let items = [item("D1", pick: "yes"), item("S2", pick: "do it"), item("D3")]
        let draft = "hello\nD1: maybe\nbye"
        XCTAssertEqual(AddToMessage.of(items, draft: draft, canWrite: true).phase, .add(1))
        let written = AddToMessage.apply(items, to: draft)
        XCTAssertEqual(written, "hello\nD1: yes\nbye\nS2: do it\n")
        XCTAssertEqual(AddToMessage.of(items, draft: written, canWrite: true).phase, .inMessage)
        // A pick changed after its line was written reads as an update, not as in the message.
        let changed = [item("D1", pick: "no"), item("S2", pick: "do it")]
        XCTAssertEqual(AddToMessage.of(changed, draft: written, canWrite: true).phase, .update)
    }

    func testAddToMessageIsGreyWithoutAComposerOrAPick() {
        XCTAssertEqual(AddToMessage.of([item("D1", pick: "yes")], draft: "", canWrite: false).phase, .disabled)
        XCTAssertEqual(AddToMessage.of([item("D1")], draft: "", canWrite: true).phase, .disabled)
    }

    func testAReportInNoSessionCountsItsPicksBeforeTheyHaveNumbers() {
        let parked = OpenItem(id: "i", title: "Q", pick: "yes", owner: OpenItemOwner(kind: .nobody))
        XCTAssertEqual(AddToMessage.of([parked], draft: "", canWrite: true, joins: true).phase, .add(1))
        XCTAssertEqual(AddToMessage.of([parked], draft: "", canWrite: true).phase, .disabled)
    }

    func testSuggestionLinesUseTheSPrefix() {
        XCTAssertEqual(
            AnswerLines.itemAnswers(in: "S5: do it\nD7 (long title): no\nSx: nope"), ["S5": "do it", "D7": "no"])
    }

    // MARK: Groups

    func testTheTabGroupsAReportApartFromFreeItemsAndPutsTheNewestFirst() {
        let items = [
            item("D1", report: "old", created: "2026-11-01T10:00:00+00:00"),
            item("D2", report: "new", created: "2026-12-02T10:00:00+00:00"),
            item("D3", report: "new", created: "2026-12-02T10:00:00+00:00"),
            item("S4", report: "new", created: "2026-12-02T10:00:00+00:00"),
        ]
        let sections = OpenItemSections(items: items)
        XCTAssertEqual(sections.needsYou.map(\.id), ["report:new", "report:old"])
        XCTAssertEqual(sections.needsYou.first?.items.map(\.label), ["D2", "D3"])
        XCTAssertEqual(sections.youCould.map(\.id), ["report:new"])
    }

    func testTheReportsWordsLeaveAZeroPartOut() {
        XCTAssertEqual(ReportsBadge.detail(unread: 7, decisions: 4), "7 unread · 4 decisions")
        XCTAssertEqual(ReportsBadge.detail(unread: 0, decisions: 4), "4 decisions")
        XCTAssertEqual(ReportsBadge.detail(unread: 0, decisions: 0), "")
    }

    // MARK: The store

    private final class FakeApi: OpenItemsApiClient, @unchecked Sendable {
        var served: [OpenItem] = []
        /// What a pick write answers, in the order the writes were made; the first is held until released.
        var picks: [String?] = []
        /// Errors the next pick writes fail with, one each, before one succeeds.
        var pickErrors: [Error] = []
        var firstPick: CheckedContinuation<Void, Never>?
        var gate = false
        let started: AsyncStream<Void>
        private let signal: AsyncStream<Void>.Continuation
        init() { (started, signal) = AsyncStream<Void>.makeStream() }

        func getOpenItems() async throws -> OpenItemsResponse { OpenItemsResponse(items: served) }
        func pickOpenItem(id: String, pick: String?) async throws -> OpenItem {
            if !pickErrors.isEmpty { throw pickErrors.removeFirst() }
            let hold = gate
            gate = false
            picks.append(pick)
            if hold {
                await withCheckedContinuation { continuation in
                    firstPick = continuation
                    signal.yield()
                }
            }
            return served[0].picking(pick)
        }
        func dismissOpenItem(id: String) async throws -> OpenItem { served[0] }
        func todoOpenItem(id: String) async throws -> OpenItem { served[0] }
        func reopenOpenItem(id: String) async throws -> OpenItem { served[0] }
        var answered: [String] = []
        func answerDecision(
            sessionId: String, number: Int, answer: String, updatedAt: String, clientMessageId: String
        ) async throws {
            answered.append("\(sessionId) \(number) \(answer)")
        }
        func transferOpenItem(id: String, to target: TransferTarget) async throws -> OpenItem { served[0] }
        func transferDynamicReport(id: String, to target: TransferTarget) async throws -> DynamicReport {
            throw PaiError.transport("unused")
        }
    }

    func testAnOlderPickAnswerDoesNotUndoLaterTyping() async throws {
        let api = FakeApi()
        api.served = [item("D1")]
        let store = OpenItemsStore(api: api, capabilities: { Capabilities(role: .guest) })
        await store.refresh()
        api.gate = true
        let first = Task { await store.pick(api.served[0], "ye") }
        var iterator = api.started.makeAsyncIterator()
        await iterator.next()
        let second = Task { await store.pick(api.served[0], "yes") }
        for _ in 0..<200 where store.pickSaver.pending(for: "id-D1")?.text != "yes" { await Task.yield() }
        api.firstPick?.resume()
        await first.value
        await second.value
        XCTAssertEqual(api.picks, ["ye", "yes"], "the newest text is the last one sent")
        XCTAssertEqual(store.items.first?.pick, "yes")
    }

    func testAPickTheServerCannotTakeStaysOnTheCardUntilItLands() async throws {
        let api = FakeApi()
        api.served = [item("D1")]
        api.pickErrors = [PaiError.http(statusCode: 503, reason: "service unavailable")]
        let store = OpenItemsStore(api: api, capabilities: { Capabilities(role: .guest) })
        await store.refresh()
        let writing = Task { await store.pick(api.served[0], "my own words") }
        for _ in 0..<200 where store.errorMessage == nil { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertNotNil(store.errorMessage, "the card says it is not saved yet")
        XCTAssertEqual(store.items.first?.pick, "my own words")
        await store.refresh()
        XCTAssertEqual(store.items.first?.pick, "my own words", "a read keeps the pick still on its way")
        store.retryPicks()
        await writing.value
        XCTAssertEqual(api.picks, ["my own words"])
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(store.items.first?.pick, "my own words")
    }

    func testOnlyAnItemWithOneAnswerForALiveSessionSendsItAsItIsTapped() async throws {
        let lone = item("S1", options: ["Do it"])
        XCTAssertEqual(lone.singleAnswer, "Do it")
        XCTAssertNil(item("D1", options: ["yes", "no"]).singleAnswer)
        XCTAssertNil(lone.picking("tomorrow").singleAnswer, "own words are waiting to be sent")

        let api = FakeApi()
        api.served = [lone]
        let store = OpenItemsStore(api: api, capabilities: { Capabilities(role: .guest) })
        await store.refresh()
        let sent = await store.send("Do it", for: lone)
        XCTAssertTrue(sent)
        XCTAssertEqual(api.answered, ["\(lone.owner.sessionId ?? "") \(lone.number ?? 0) Do it"])
    }

    func testAClosedItemStaysForItsUndoUntilTheViewLeaves() async {
        let api = FakeApi()
        api.served = [item("D1")]
        let store = OpenItemsStore(api: api, capabilities: { Capabilities(role: .guest) })
        await store.refresh()
        api.served = [item("D1", state: .dismissed)]
        await store.close(store.items[0], as: .dismissed)
        await store.refresh()
        XCTAssertEqual(store.items.count, 1)
        XCTAssertTrue(store.openItems.isEmpty)
        store.clearClosed()
        XCTAssertTrue(store.items.isEmpty)
    }
}
