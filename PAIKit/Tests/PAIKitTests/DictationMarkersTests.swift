import Foundation
import XCTest

@testable import PAIKit

/// The same cases as the web's `splitSttMarkers`.
final class DictationMarkersTests: XCTestCase {

    func testAMarkerCountsWhereADictationPutsIt() {
        let cases: [(String, [DictationMarkers.Segment])] = [
            ("stt-rec: hello world", [.dictated, .text("hello world")]),
            ("foo stt-rec: bar", [.text("foo "), .dictated, .text("bar")]),
            ("stt-rec: foo stt-rec: bar", [.dictated, .text("foo "), .dictated, .text("bar")]),
            ("typed\nstt-rec: bar", [.text("typed\n"), .dictated, .text("bar")]),
            ("afstt-rec: bar", [.text("afstt-rec: bar")]),
            (
                "before\n```\nstt-rec: code\n```\nstt-rec: after 🎤",
                [.text("before\n"), .text("```\nstt-rec: code\n```"), .text("\n"), .dictated, .text("after 🎤")]
            ),
            ("", []),
        ]
        for (text, segments) in cases { XCTAssertEqual(DictationMarkers.split(text), segments, text) }
    }

    private func sent(_ content: String, subtype: String? = nil) -> Message {
        Message(
            id: 1, sessionId: "s", type: .user, subtype: subtype, outboxId: nil, timestamp: nil, content: content,
            thinking: nil, toolCalls: nil, toolResult: nil, hookSummary: nil, tokens: nil, origin: nil,
            originMeta: nil, createdAt: nil)
    }

    /// A hit's range is in the text the bubble draws, which has no marker in it.
    func testSearchCountsInTheWordsTheBubbleShows() throws {
        for subtype in [nil, "resent", "pai_message"] {
            let message = sent("typed stt-rec: the lamp stt-rec: and the lamp", subtype: subtype)
            let hits = TranscriptSearchIndex.hits(in: [message], query: "lamp").hits
            let shown = try XCTUnwrap(
                TranscriptRowPlan.cards(for: message, isRevealed: { _ in false }).first?.blocks.first)
            XCTAssertEqual(hits.count, 2)
            for hit in hits { XCTAssertEqual((shown.plainText as NSString).substring(with: hit.range), "lamp") }
            XCTAssertEqual(TranscriptSearchIndex.hits(in: [message], query: "stt-rec").hits, [])
        }
    }
}
