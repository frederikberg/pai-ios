import XCTest

@testable import PAIKit

private actor FakeDefinitionsApi: SessionModelDefinitionsApiClient {
    var definitions: SessionModelDefinitions
    var failure: PaiError?
    private(set) var calls: [String] = []
    private(set) var fromIds: [String] = []
    init(_ definitions: SessionModelDefinitions) { self.definitions = definitions }
    func fail(with error: PaiError?) { failure = error }
    func getSessionModelDefinitions() async throws -> SessionModelDefinitions { definitions }
    func revertSessionModelDefinition(family: String, fromModelId: String) async throws -> SessionModelDefinition {
        calls.append("revert \(family)")
        fromIds.append(fromModelId)
        if let failure { throw failure }
        let row = definitions.definitions.first { $0.family == family }!
        return SessionModelDefinition(
            family: family, modelId: row.previousModelId ?? "", label: row.previousLabel ?? "",
            skippedModelId: row.modelId)
    }
    func followSessionModelDefinition(family: String, fromModelId: String) async throws -> SessionModelDefinition {
        calls.append("follow \(family)")
        fromIds.append(fromModelId)
        let row = definitions.definitions.first { $0.family == family }!
        return SessionModelDefinition(family: family, modelId: row.skippedModelId ?? "", label: "Opus 5.6")
    }
}

/// The owner's page of Claude Code session models: what it says about a name, and that its one
/// button replaces the row with the server's answer.
@MainActor
final class SessionModelDefinitionsTests: XCTestCase {
    private func fixture() throws -> SessionModelDefinitions {
        try JSONDecoder().decode(
            SessionModelDefinitions.self, from: Data(PaiFixtures.sessionModelDefinitions.utf8))
    }

    func testAMovedNameOffersGoingBackAndNamesTheMachineThatStaysBehind() async throws {
        let opus = try XCTUnwrap(fixture().definitions.first { $0.family == "opus" })
        XCTAssertEqual(opus.backTitle, "Back to 5.5")
        XCTAssertNil(opus.useAgainTitle)
        XCTAssertEqual(opus.machineLine(opus.machines[0]), "pai-vm ✓")
        XCTAssertEqual(
            opus.machineLine(opus.machines[1]),
            "laptop: still 5.5, its Claude Code 2.1.352 is refused 5.6")
    }

    func testASkippedVersionOffersTakingItAgainInsteadOfGoingBack() async throws {
        let sonnet = try XCTUnwrap(fixture().definitions.first { $0.family == "sonnet" })
        XCTAssertNil(sonnet.backTitle)
        XCTAssertEqual(sonnet.skippedLabel, "Sonnet 5.6")
        XCTAssertEqual(sonnet.useAgainTitle, "Use 5.6 again")
    }

    func testGoingBackReplacesTheRowWithTheServersAnswer() async throws {
        let api = FakeDefinitionsApi(try fixture())
        let store = SessionModelDefinitionsStore(api: api)
        await store.load()
        await store.goBack("opus")
        let opus = try XCTUnwrap(store.definitions?.first { $0.family == "opus" })
        XCTAssertEqual(opus.modelId, "claude-opus-5-5")
        XCTAssertEqual(opus.skippedModelId, "claude-opus-5-6")
        XCTAssertEqual(store.definitions?.count, 2)
    }

    func testARefusalIsShownAndLeavesTheRowAlone() async throws {
        let api = FakeDefinitionsApi(try fixture())
        await api.fail(with: .detail("nothing to go back to", statusCode: 409))
        let store = SessionModelDefinitionsStore(api: api)
        await store.load()
        await store.goBack("opus")
        XCTAssertNotNil(store.actionError)
        XCTAssertEqual(store.definitions?.first { $0.family == "opus" }?.modelId, "claude-opus-5-6")
    }

    private func machine(_ json: String, wanted: String = "claude-opus-5-6") throws -> String {
        let row = """
            {"family":"opus","model_id":"\(wanted)","label":"Opus 5.6","machines":[\(json)]}
            """
        let def = try JSONDecoder().decode(SessionModelDefinition.self, from: Data(row.utf8))
        return def.machineLine(def.machines[0])
    }

    func testAMachineTheAPIRefusedAndOneNotCheckedYetReadDifferently() async throws {
        let behind =
            #""agent":"laptop","online":true,"claude_version":"2.1.352","effective_model_id":"claude-opus-5-5""#
        let refused = try machine("{\(behind),\"support\":{\"claude-opus-5-6\":{\"ok\":false,\"refused\":true}}}")
        XCTAssertEqual(refused, "laptop: still 5.5, its Claude Code 2.1.352 is refused 5.6")
        // An entry from an agent that sends no flag counts as refused.
        let legacy = try machine("{\(behind),\"support\":{\"claude-opus-5-6\":{\"ok\":false}}}")
        XCTAssertEqual(legacy, refused)
        let unsure = try machine("{\(behind),\"support\":{\"claude-opus-5-6\":{\"ok\":false,\"refused\":false}}}")
        XCTAssertEqual(unsure, "laptop: still 5.5, 5.6 could not be checked yet, trying again")
        let unknown = try machine("{\(behind),\"support\":{}}")
        XCTAssertEqual(unknown, "laptop: still 5.5, 5.6 not checked yet")
    }

    func testAnOldAgentWithNoSupportMapStillReads() async throws {
        let online = try machine(#"{"agent":"laptop","online":true,"effective_model_id":null,"support":null}"#)
        XCTAssertEqual(
            online,
            "laptop: its PAI agent is older and does not check models yet, so its Claude Code picks opus itself")
        let offline = try machine(#"{"agent":"laptop","online":false,"support":null}"#)
        XCTAssertTrue(offline.hasSuffix("picks opus itself, offline"))
    }

    func testAnOfflineMachineSaysWhereItStandsAndThatItIsOffline() async throws {
        let line = try machine(
            #"{"agent":"laptop","online":false,"effective_model_id":"claude-opus-5-5","support":{}}"#)
        XCTAssertEqual(line, "laptop: still 5.5, offline")
        let inStep = try machine(#"{"agent":"vm","online":false,"effective_model_id":"claude-opus-5-6","support":{}}"#)
        XCTAssertEqual(inStep, "vm ✓ (offline)")
    }

    func testBackAndUseAgainSendTheIdTheScreenShowedAndARefusalReReadsThePage() async throws {
        let api = FakeDefinitionsApi(try fixture())
        let store = SessionModelDefinitionsStore(api: api)
        await store.load()
        await store.goBack("opus")
        await store.useSkippedAgain("sonnet")
        let sent = await api.fromIds
        XCTAssertEqual(sent, ["claude-opus-5-6", "claude-sonnet-5-5"])
        await api.fail(with: .detail("Opus means Opus 5.5 by now", statusCode: 409))
        await store.goBack("opus")
        XCTAssertNotNil(store.actionError)
    }
}
