import Foundation
import Testing

@testable import PAIKit

/// `Resources/image-text-cases.json` is pai-cloud's `shared/image-text-cases.json` with the
/// directory above `.claude` in its example paths renamed (`/var/lib/app`) and nothing else changed: what the
/// backend composes for a message that carries pictures as text, and what a client must read back
/// from it.
@Suite("Pictures sent as text")
struct ImageTextTests {
    struct Cases: Decodable {
        struct Reading: Decodable {
            let state: String
            let text: String
        }
        struct Composed: Decodable {
            let name: String
            let text: String
            let paths: [String]
            let texts: [String: Reading]
            let content: String
        }
        struct ParseOnly: Decodable {
            let name: String
            let content: String
            let text: String
            let paths: [String]
            let texts: [String: Reading]
        }
        let cases: [Composed]
        let parseOnly: [ParseOnly]

        enum CodingKeys: String, CodingKey {
            case cases
            case parseOnly = "parse_only"
        }
    }

    static func load() throws -> Cases {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Resources/image-text-cases.json")
        return try JSONDecoder().decode(Cases.self, from: Data(contentsOf: path))
    }

    private func readings(_ texts: [String: Cases.Reading]) -> [String: ImageText] {
        texts.mapValues { ImageText(state: $0.state, text: $0.text) }
    }

    @Test("Every composed message parses back to its typed text, paths and readings")
    func composedCasesParse() throws {
        let cases = try Self.load()
        #expect(cases.cases.count >= 7, "case table looks truncated")
        for c in cases.cases {
            let parsed = MessageRouting.extractAttachments(c.content)
            #expect(parsed.text == c.text, "\(c.name): text")
            #expect(parsed.paths == c.paths, "\(c.name): paths")
            #expect(parsed.imageTexts == readings(c.texts), "\(c.name): readings")
        }
    }

    @Test("Content no backend composes is read as given")
    func parseOnlyCases() throws {
        for c in try Self.load().parseOnly {
            let parsed = MessageRouting.extractAttachments(c.content)
            #expect(parsed.text == c.text, "\(c.name): text")
            #expect(parsed.paths == c.paths, "\(c.name): paths")
            #expect(parsed.imageTexts == readings(c.texts), "\(c.name): readings")
        }
    }

    @Test("The path-only reading of a message is unchanged by the readings")
    func pathsOnlyEntryPoint() throws {
        let c = try #require(try Self.load().cases.first)
        let paths = MessageRouting.extractAttachmentPaths(c.content)
        #expect(paths.text == c.text)
        #expect(paths.paths == c.paths)
    }

    @Test("A sent message reports what became of its pictures, a command's arguments included")
    func messagesReportTheirReadings() throws {
        let c = try #require(try Self.load().cases.first)
        func message(subtype: String?, content: String) throws -> Message {
            let object: [String: Any?] = [
                "id": 1, "session_id": "s", "type": "user", "subtype": subtype, "content": content,
            ]
            let data = try JSONSerialization.data(withJSONObject: object.compactMapValues { $0 })
            return try JSONDecoder().decode(Message.self, from: data)
        }
        let user = try message(subtype: nil, content: c.content)
        let command = try message(subtype: "command", content: "/ask\n\n" + c.content)
        #expect(MessageRouting.imageTexts(of: user) == readings(c.texts))
        #expect(MessageRouting.imageTexts(of: command) == readings(c.texts))
    }

    @Test("A draft attachment from a backend without the fields reads as a plain file")
    func olderDraftRowDecodes() throws {
        let json = #"""
            {"id":"a","filename":"q.png","path":"/p","size":3,"content_type":null,"state":"stored","created_at":"t"}
            """#
        let row = try JSONDecoder().decode(DraftAttachment.self, from: Data(json.utf8))
        #expect(row.readAs == "image")
        #expect(row.textState == nil)
        #expect(row.textChars == 0)
    }

    @Test("A draft attachment row carries its reading")
    func draftRowDecodes() throws {
        let json = #"""
            {"id":"a","filename":"q.png","path":"/p","size":3,"content_type":"image/png","state":"stored",
             "read_as":"text","text_state":"ready","text_chars":42,"created_at":"t"}
            """#
        let row = try JSONDecoder().decode(DraftAttachment.self, from: Data(json.utf8))
        #expect(row.readAs == "text")
        #expect(row.textState == "ready")
        #expect(row.textChars == 42)
    }
}
