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
        struct ActCase: Decodable {
            let line: String
            let answer: String?
        }
        struct ActLines: Decodable {
            let title: String
            let cases: [ActCase]
        }
        let decisionBlocks: [BlockCase]
        let answerLines: AnswerLines
        let actLines: ActLines

        enum CodingKeys: String, CodingKey {
            case decisionBlocks = "decision_blocks"
            case answerLines = "answer_lines"
            case actLines = "act_lines"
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

    @Test("Every answer line case answers the decisions of the fixture")
    func answerLines() throws {
        let fixture = try Self.load()
        #expect(fixture.answerLines.cases.count >= 18, "case table looks truncated")
        for item in fixture.answerLines.cases {
            let got = Dictionary(
                uniqueKeysWithValues: AnswerLines.decisionAnswers(in: item.text).map { (String($0.key), $0.value) })
            #expect(got == item.answers, "\(item.text.debugDescription)")
        }
    }

    @Test("Every Do line case answers the could-act item of the fixture")
    func actLines() throws {
        let fixture = try Self.load()
        #expect(fixture.actLines.cases.count >= 13, "case table looks truncated")
        for item in fixture.actLines.cases {
            let got = AnswerLines.actAnswer(title: fixture.actLines.title, in: item.line)
            #expect(got == item.answer, "\(item.line.debugDescription)")
        }
    }
}
