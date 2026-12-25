import XCTest

@testable import PAIKit

/// A name that moved since the session started offers a catch-up row; the same model in another
/// spelling, another family or an older server does not.
@MainActor
final class ModelStalenessTests: XCTestCase {
    private func opus(_ modelId: String?, version: String? = "Opus 5.6") -> SessionModelInfo {
        SessionModelInfo(
            id: "opus", effortLevels: [], label: "Opus", engine: "claude", modelId: modelId,
            versionLabel: modelId == nil ? nil : version)
    }

    private func session(model: String?, liveModel: String?, pending: String? = nil) throws -> Session {
        func quoted(_ value: String?) -> String { value.map { "\"\($0)\"" } ?? "null" }
        let json = """
            {"id":"s1","session_type":"home","status":"active","state":null,"blocker":null,
             "title":null,"title_locked":null,"initial_message":null,"session_tokens":0,
             "claude_session_id":null,"cse_id":null,"created_at":null,"updated_at":null,
             "last_activity_at":null,"working_dir":null,"model":\(quoted(model)),
             "live_model":\(quoted(liveModel)),"pending_model":\(quoted(pending))}
            """
        return try JSONDecoder().decode(Session.self, from: Data(json.utf8))
    }

    func testANewerNameOffersAnUpdateAndAnOlderOneAGoBack() async throws {
        let update = try XCTUnwrap(ModelStaleness(entry: opus("claude-opus-5-6"), liveModel: "claude-opus-5-5"))
        XCTAssertEqual(update.kind, .update)
        XCTAssertEqual(update.rowLabel(name: "Opus"), "Opus · update to 5.6")
        XCTAssertEqual(update.running, "Opus 5.5")
        let back = try XCTUnwrap(
            ModelStaleness(entry: opus("claude-opus-5-5", version: "Opus 5.5"), liveModel: "claude-opus-5-6"))
        XCTAssertEqual(back.rowLabel(name: "Opus"), "Opus · back to 5.5")
    }

    func testVersionsCompareNumericallySoFiveTenIsNewerThanFiveNine() async throws {
        let stale = try XCTUnwrap(
            ModelStaleness(entry: opus("claude-opus-5-9", version: "Opus 5.9"), liveModel: "claude-opus-5-10"))
        XCTAssertEqual(stale.kind, .back)
        XCTAssertEqual(stale.target, "5.9")
    }

    func testADatedSnapshotOrContextSuffixOfTheSameIdIsInStep() async throws {
        XCTAssertNil(ModelStaleness(entry: opus("claude-opus-5-6"), liveModel: "claude-opus-5-6[1m]"))
        XCTAssertNil(ModelStaleness(entry: opus("claude-opus-5-6"), liveModel: "claude-opus-5-6-20261201"))
    }

    func testAnotherFamilyAnUnknownIdOrAnOlderServerSayNothing() async throws {
        XCTAssertNil(ModelStaleness(entry: opus("claude-opus-5-6"), liveModel: "claude-sonnet-5-5"))
        XCTAssertNil(ModelStaleness(entry: opus(nil), liveModel: "claude-opus-5-5"))
        XCTAssertNil(ModelStaleness(entry: opus("claude-opus-5-6"), liveModel: nil))
        XCTAssertNil(ModelStaleness(entry: nil, liveModel: "claude-opus-5-5"))
    }

    func testTheNoteNamesWhatRunsWhatTheNameMeansAndTheCost() async throws {
        let stale = try XCTUnwrap(ModelStaleness(entry: opus("claude-opus-5-6"), liveModel: "claude-opus-5-5[1m]"))
        XCTAssertEqual(
            stale.note(name: "Opus"),
            "This session still runs Opus 5.5; Opus now means 5.6. "
                + "Changing it mid-session re-reads the whole conversation at full price.")
    }

    func testTheSessionsOwnNameIsTheOneThatCatchesUpUnlessASwitchIsInFlight() async throws {
        let catalog = SessionModelCatalog(models: [opus("claude-opus-5-6")], defaultModel: "opus")
        let running = try session(model: "opus", liveModel: "claude-opus-5-5")
        XCTAssertEqual(SessionModelSwitch.staleness(running, live: nil, catalog: catalog)?.name, "opus")
        // A session naming no model follows the catalogue's default.
        let unnamed = try session(model: nil, liveModel: "claude-opus-5-5")
        XCTAssertEqual(SessionModelSwitch.staleness(unnamed, live: nil, catalog: catalog)?.name, "opus")
        let switching = try session(model: "opus", liveModel: "claude-opus-5-5", pending: "sonnet")
        XCTAssertNil(SessionModelSwitch.staleness(switching, live: nil, catalog: catalog))
        let inStep = try session(model: "opus", liveModel: "claude-opus-5-6")
        XCTAssertNil(SessionModelSwitch.staleness(inStep, live: nil, catalog: catalog))
    }

    func testTheCatchUpSendsTheUnchangedSwitchWithTheName() async throws {
        let api = FakeSessionModelApi()
        let store = SessionModelSwitchStore(sessionId: "s1", api: api)
        let plain = await store.choose("opus", current: "opus")
        XCTAssertEqual(plain, .unchanged)
        let caught = await store.choose("opus", current: "opus", catchUp: true)
        XCTAssertEqual(caught, .switched)
        let calls = await api.setCalls
        XCTAssertEqual(calls.map(\.model), ["opus"])
    }
}
