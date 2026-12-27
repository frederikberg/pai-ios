import Foundation
import XCTest

@testable import PAIKit

/// The fold of a transcript into conversation and work, held to the cases the web is held to. The
/// file is a byte-identical copy of pai-cloud's `shared/conversation-rows-cases.json`.
@MainActor
final class ConversationTests: XCTestCase {

    private static let cases: [String: Any] = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Resources/conversation-rows-cases.json")
        let data = (try? Data(contentsOf: url)) ?? Data()
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }()

    private func messages(_ raw: Any?) throws -> [Message] {
        let objects = try XCTUnwrap(raw as? [[String: Any]]).map { $0.merging(["session_id": "s"]) { own, _ in own } }
        let messages = try JSONDecoder().decode([Message].self, from: JSONSerialization.data(withJSONObject: objects))
        XCTAssertFalse(messages.isEmpty)
        return messages
    }

    /// The rows as the cases write them.
    private func written(_ conversation: Conversation) -> NSArray {
        conversation.rows.map { row -> Any in
            switch row {
            case .message(let message): message.id
            case .line(let id, let messages): ["line": id, "messages": messages.map(\.id)] as [String: Any]
            }
        } as NSArray
    }

    private func numbers(_ raw: Any?) -> [Int: Int] {
        Dictionary(
            uniqueKeysWithValues: (raw as? [String: Int] ?? [:]).compactMap { key, value in Int(key).map { ($0, value) }
            })
    }

    func testEveryCaseFoldsAsWritten() async throws {
        let cases = try XCTUnwrap(Self.cases["cases"] as? [[String: Any]])
        XCTAssertGreaterThan(cases.count, 20)
        for entry in cases {
            let name = entry["name"] as? String ?? ""
            let conversation = Conversation(of: try messages(entry["messages"]))
            XCTAssertEqual(written(conversation), entry["rows"] as? NSArray, name)

            let showing = numbers(entry["showing"])
            XCTAssertFalse(showing.isEmpty, name)
            for (id, row) in showing { XCTAssertEqual(conversation.showing(id), row, "\(name): showing \(id)") }
            for (id, row) in showing.merging(numbers(entry["at"]), uniquingKeysWith: { $1 }) {
                XCTAssertEqual(conversation.at(id), row, "\(name): at \(id)")
            }
            for (key, words) in [
                ("opensWith", { (summary: WorkSummary) in summary.headlineText }), ("time", { $0.answeredAfter ?? "" }),
            ] {
                for (id, expected) in entry[key] as? [String: String] ?? [:] {
                    XCTAssertEqual(line(Int(id), in: conversation).map { words(WorkSummary(of: $0)) }, expected, name)
                }
            }
        }
    }

    private func line(_ id: Int?, in conversation: Conversation) -> [Message]? {
        for case .line(let lineId, let messages) in conversation.rows where lineId == id { return messages }
        return nil
    }

    func testALineKeepsItsIdWhileTheTranscriptGrows() async throws {
        let growth = try XCTUnwrap(Self.cases["growth"] as? [[String: Any]])
        XCTAssertGreaterThan(growth.count, 3)
        for entry in growth {
            var shown: Conversation?
            for (index, step) in try XCTUnwrap(entry["steps"] as? [[String: Any]]).enumerated() {
                let conversation = Conversation(of: try messages(step["messages"]), continuing: shown)
                XCTAssertEqual(written(conversation), step["rows"] as? NSArray, "\(entry["name"] ?? "") step \(index)")
                shown = conversation
            }
        }
    }

    /// Folding on from where the last fold stopped gives what folding everything at once gives,
    /// wherever the arrivals are cut: every case after the other as one session, in pieces of any size.
    func testArrivalsFoldLikeTheWholeSession() async throws {
        let cases = try XCTUnwrap(Self.cases["cases"] as? [[String: Any]])
        var session: [[String: Any]] = []
        for fields in cases.flatMap({ $0["messages"] as? [[String: Any]] ?? [] }) {
            session.append(fields.merging(["id": session.count + 1]) { $1 })
        }
        let messages = try messages(session)
        XCTAssertGreaterThan(messages.count, 100)
        for size in [1, 2, 3, 7, 50] {
            var grown: Conversation?
            for end in stride(from: size, through: messages.count + size, by: size) {
                let loaded = Array(messages.prefix(end))
                let next = Conversation(of: loaded, continuing: grown)
                XCTAssertEqual(contents(next), contents(Conversation(of: loaded)), "\(size) at a time, up to \(end)")
                grown = next
            }
        }
    }

    /// The messages each row holds. A line's id is left out: it says how the line was first shown.
    private func contents(_ conversation: Conversation) -> [[Int]] {
        conversation.rows.map { row in
            switch row {
            case .message(let message): [message.id]
            case .line(_, let messages): [0] + messages.map(\.id)
            }
        }
    }
}
