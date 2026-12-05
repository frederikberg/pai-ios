import Foundation
import Testing

@testable import PAIKit

/// `Resources/decision-blocks.json` is a byte-identical copy of pai-cloud's
/// `docs/fixtures/decision-blocks.json`, the case table the server's and the web's own tests read
/// too: a block the server counts at a position, and an answer line it accepts, must be read the
/// same way here, or a card is drawn at the wrong block and a line is shown as in the message
/// that the server leaves unmarked.
@Suite("Shared decision fixture")
struct DecisionFixtureTests {
    struct Fixture: Decodable {
        struct BlockCase: Decodable {
            let name: String
            let text: String
            let blocks: [String]
        }
        struct AnswerCase: Decodable {
            let text: String
            let answers: [String: String]
        }
        struct AnswerLines: Decodable { let cases: [AnswerCase] }
        let decisionBlocks: [BlockCase]
        let answerLines: AnswerLines

        enum CodingKeys: String, CodingKey {
            case decisionBlocks = "decision_blocks"
            case answerLines = "answer_lines"
        }
    }

    static func load() throws -> Fixture {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Resources/decision-blocks.json")
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: path))
    }

    @Test("Every decision block case reads the blocks and positions of the fixture")
    func decisionBlocks() throws {
        let fixture = try Self.load()
        #expect(fixture.decisionBlocks.count >= 12, "case table looks truncated")
        for item in fixture.decisionBlocks {
            let found = DecisionMarkers.split(item.text).compactMap { segment -> (Int, String)? in
                if case .block(let position, let text) = segment { (position, text) } else { nil }
            }
            #expect(found.map(\.1) == item.blocks, "\(item.name): block text")
            #expect(found.map(\.0) == Array(item.blocks.indices), "\(item.name): block positions")
        }
    }

    @Test("A decision line inside a suggestion block belongs to the suggestion")
    func decisionInsideSuggestion() {
        let text = "> [!suggestion] Try it\n> [!decision] Which one?\n> Recommended: a\n\n> [!decision] Real\n> - a"
        let segments = DecisionMarkers.split(text)
        let blocks = segments.compactMap { segment -> (Int, String)? in
            if case .block(let position, let text) = segment { (position, text) } else { nil }
        }
        #expect(blocks.map(\.0) == [0])
        #expect(blocks.map(\.1) == ["> [!decision] Real\n> - a"])
        guard case .markdown(let kept) = segments.first else {
            Issue.record("no leading text")
            return
        }
        #expect(kept.contains("> [!decision] Which one?"))
    }

    @Test("Every answer line case answers the decisions of the fixture")
    func answerLines() throws {
        let fixture = try Self.load()
        #expect(fixture.answerLines.cases.count >= 18, "case table looks truncated")
        for item in fixture.answerLines.cases {
            var got: [String: String] = [:]
            for (label, answer) in AnswerLines.itemAnswers(in: item.text) where label.hasPrefix("D") {
                got[String(label.dropFirst())] = answer
            }
            #expect(got == item.answers, "\(item.text.debugDescription)")
        }
    }
}
