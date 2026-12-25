import XCTest

@testable import PAIKit

/// The server words what each model name means now (`model_id`, `version_label`,
/// `default_model`); a build reads them where it has them and shows today's labels where an older
/// server sends none.
@MainActor
final class SessionModelVersionTests: XCTestCase {
    private func decode(_ json: String) throws -> SessionModelsResponse {
        try JSONDecoder().decode(SessionModelsResponse.self, from: Data(json.utf8))
    }

    private let current = """
        {"models": [
          {"id": "opus", "label": "Opus", "engine": "claude", "effort_levels": ["low"],
           "model_id": "claude-opus-5-6", "version_label": "Opus 5.6"},
          {"id": "hermes:kimi", "label": "Hermes · Kimi", "engine": "hermes", "effort_levels": []}
        ], "default_model": "opus", "fast_default_model": "sonnet", "fast_default_thinking": "low"}
        """

    private let older = """
        {"models": [{"id": "opus", "label": "Opus", "engine": "claude", "effort_levels": ["low"]}],
         "fast_default_model": "sonnet", "fast_default_thinking": "low"}
        """

    func testPickerRowsReadNameAndVersion() async throws {
        let catalog = SessionModelCatalog(try decode(current))
        XCTAssertEqual(catalog.models[0].pickerLabel, "Opus · 5.6")
        XCTAssertEqual(catalog.models[1].pickerLabel, "Hermes · Kimi")
        XCTAssertEqual(catalog.defaultVersionLabel, "Opus 5.6")
    }

    func testAnOlderServerKeepsTodaysLabels() async throws {
        let catalog = SessionModelCatalog(try decode(older))
        XCTAssertEqual(catalog.models[0].pickerLabel, "Opus")
        XCTAssertNil(catalog.defaultVersionLabel)
    }

    func testBadgeReadsTheServersVersionForAnIdNoTableKnows() async throws {
        let catalog = SessionModelCatalog(try decode(current.replacingOccurrences(of: "5-6", with: "7-1")))
        let session = try sessionJSON(liveModel: "claude-opus-7-1[1m]")
        XCTAssertEqual(SessionModelSwitch.badgeLabel(session, live: nil, catalog: catalog), "Opus 5.6")
        // The same id without a catalogue reads from the id itself, not as "Opus 7 1".
        XCTAssertEqual(SessionModelSwitch.badgeLabel(session, live: nil), "Opus 7.1")
    }

    private func sessionJSON(liveModel: String) throws -> Session {
        let json = """
            {"id":"s1","session_type":"home","status":"active","state":null,
             "blocker":null,"title":null,"title_locked":null,"initial_message":null,"session_tokens":0,
             "claude_session_id":null,"cse_id":null,"created_at":null,"updated_at":null,
             "last_activity_at":null,"working_dir":null,"model":"opus","live_model":"\(liveModel)"}
            """
        return try JSONDecoder().decode(Session.self, from: Data(json.utf8))
    }
}
