import Foundation
import XCTest

@testable import PAIKit

@MainActor
final class TranscriptViewSwitchTests: XCTestCase {

    private func message(_ id: Int, _ type: MessageType, _ content: String?) -> Message {
        Message(
            id: id, sessionId: "s", type: type, subtype: nil, outboxId: nil, timestamp: nil, content: content,
            thinking: content == nil ? "hm" : nil, toolCalls: nil, toolResult: nil, hookSummary: nil, tokens: nil,
            origin: nil, originMeta: nil, createdAt: nil)
    }

    /// Asked at 1, 11, 21 …, worked on in the eight messages after, answered at 10, 20, 30 …
    private func turns(_ count: Int) -> [Message] {
        (1...(count * 10)).map { id in
            switch id % 10 {
            case 1: message(id, .user, "question \(id)")
            case 0: message(id, .assistant, "answer \(id)")
            default: message(id, .assistant, nil)
            }
        }
    }

    private func at(_ id: Int, _ offset: Double) -> TranscriptRowPosition { .init(messageId: id, offset: offset) }

    func testAMessageBothViewsDrawStaysWhereItIs() async {
        var views = TranscriptViewSwitch()
        let landing = views.leave(
            .everything, isFollowing: false, top: at(9, -30), readable: [at(9, -30), at(10, 40), at(11, 90)],
            conversation: Conversation(of: turns(3)), isLoaded: { _ in true })
        XCTAssertEqual(landing, .at(at(10, 40), ring: false))
    }

    func testAScreenOfWorkComesToItsLineAndBackToTheStep() async {
        var views = TranscriptViewSwitch()
        let conversation = Conversation(of: turns(3))
        let there = views.leave(
            .everything, isFollowing: false, top: at(5, -12), readable: [at(5, -12), at(6, 30)],
            conversation: conversation, isLoaded: { _ in true })
        XCTAssertEqual(there, .at(at(5, TranscriptViewSwitch.landedLineOffset), ring: true))
        XCTAssertEqual(conversation.at(5), 9)

        // An answer is readable there, and would be the message to keep had the reader moved.
        let onScreen = (top: at(9, 8), readable: [at(9, 8), at(10, 50)])
        var moved = views
        let back = views.leave(
            .conversation, isFollowing: false, top: onScreen.top, readable: onScreen.readable,
            conversation: conversation, isLoaded: { _ in true })
        XCTAssertEqual(back, .at(at(5, -12), ring: false))

        moved.forget()
        let elsewhere = moved.leave(
            .conversation, isFollowing: false, top: onScreen.top, readable: onScreen.readable,
            conversation: conversation, isLoaded: { _ in true })
        XCTAssertEqual(elsewhere, .at(at(10, 50), ring: false))
    }

    func testALookKeepsTheWayBackWhateverIsReadThere() async {
        var views = TranscriptViewSwitch()
        let conversation = Conversation(of: turns(3))
        func leave(_ shown: TranscriptView, _ top: TranscriptRowPosition) -> TranscriptViewLanding? {
            views.leave(
                shown, isFollowing: false, top: top, readable: [top], conversation: conversation,
                isLoaded: { _ in true })
        }
        _ = leave(.conversation, at(9, 8))
        views.beginLook()
        views.forget()
        XCTAssertEqual(leave(.everything, at(21, 0)), .at(at(9, 8), ring: false))

        // The look is over: moving in the conversation counts again.
        views.forget()
        XCTAssertEqual(leave(.conversation, at(20, 5)), .at(at(20, 5), ring: false))
    }

    func testFollowingStaysFollowingAndIsComeBackTo() async {
        var views = TranscriptViewSwitch()
        let conversation = Conversation(of: turns(3))
        let there = views.leave(
            .everything, isFollowing: true, top: at(25, 0), readable: [at(30, 100)], conversation: conversation,
            isLoaded: { _ in true })
        XCTAssertEqual(there, .following)
        let back = views.leave(
            .conversation, isFollowing: false, top: at(20, 0), readable: [at(20, 0)], conversation: conversation,
            isLoaded: { _ in true })
        XCTAssertEqual(back, .following)
    }

    func testALineAloneOnScreenComesToTheFirstStepItFolds() async {
        var views = TranscriptViewSwitch()
        let landing = views.leave(
            .conversation, isFollowing: false, top: at(9, 3), readable: [at(9, 3)],
            conversation: Conversation(of: turns(1)), isLoaded: { _ in true })
        XCTAssertEqual(landing, .at(at(2, 3), ring: false))
    }

    /// The place to come back to can be gone, when the window was replaced meanwhile.
    func testAPlaceNoLongerLoadedIsNotLandedOn() async {
        var views = TranscriptViewSwitch()
        let conversation = Conversation(of: turns(3))
        _ = views.leave(
            .everything, isFollowing: false, top: at(5, 0), readable: [], conversation: conversation,
            isLoaded: { _ in true })
        let back = views.leave(
            .conversation, isFollowing: false, top: at(20, 0), readable: [at(20, 0)], conversation: conversation,
            isLoaded: { $0 > 10 })
        XCTAssertEqual(back, .at(at(20, 0), ring: false))
    }

    // MARK: - What the full view gets of a long conversation

    private func store(_ count: Int, hasOlder: Bool = true) -> TranscriptStore {
        let store = TranscriptStore()
        store.messages["s"] = turns(count / 10)
        store.windows["s"] = TranscriptWindow(
            oldestLoadedId: 1, hasOlder: hasOlder, bootstrapped: true, newestLoadedId: count)
        return store
    }

    func testACutWindowJoinsTheRestOnAgain() async throws {
        for (around, first, last) in [(3000, 2850, 3149), (20, 1, 300), (4990, 4701, 5000)] {
            let store = store(5000)
            let whole = store.messages["s"]
            let stretch = try XCTUnwrap(store.cutAround(around, sessionId: "s", keep: 300, whenOver: 600))
            XCTAssertEqual(store.messages["s"]?.first?.id, first)
            XCTAssertEqual(store.messages["s"]?.last?.id, last)
            XCTAssertEqual(store.window(for: "s").oldestLoadedId, first)
            XCTAssertTrue(store.window(for: "s").hasOlder)
            XCTAssertEqual(store.window(for: "s").hasNewer, last < 5000)

            store.widen(with: stretch, sessionId: "s")
            XCTAssertEqual(store.messages["s"], whole)
            XCTAssertFalse(store.window(for: "s").hasNewer)
            XCTAssertEqual(store.window(for: "s").oldestLoadedId, 1)
        }
        XCTAssertNil(store(600).cutAround(300, sessionId: "s", keep: 300, whenOver: 600))
    }

    /// What arrives while the end is cut off is held aside, and is still to be fetched afterwards.
    func testAnArrivalDuringTheCutIsNotLost() async throws {
        let store = store(5000)
        let stretch = try XCTUnwrap(store.cutAround(3000, sessionId: "s", keep: 300, whenOver: 600))
        store.foldLiveEntries(sessionId: "s", entries: [message(5001, .assistant, "new")])
        store.widen(with: stretch, sessionId: "s")
        XCTAssertEqual(store.messages["s"]?.last?.id, 5000)
        XCTAssertTrue(store.window(for: "s").hasNewer)
        XCTAssertEqual(store.getPendingNewerHighWaterMark("s"), 5001)
    }

    /// A stretch that shares nothing with a window a jump has replaced would leave a gap.
    func testAStretchThatSharesNothingIsNotJoined() async throws {
        let store = store(5000)
        let stretch = try XCTUnwrap(store.cutAround(3000, sessionId: "s", keep: 300, whenOver: 600))
        store.replaceWindow(sessionId: "s", entries: [message(9000, .user, "far")], aroundId: 9000, limit: 150)
        store.widen(with: stretch, sessionId: "s")
        XCTAssertEqual(store.messages["s"]?.map(\.id), [9000])
    }
}
