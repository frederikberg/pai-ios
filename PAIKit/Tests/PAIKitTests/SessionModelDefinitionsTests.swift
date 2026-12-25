import XCTest

@testable import PAIKit

private actor FakeDefinitionsApi: SessionModelDefinitionsApiClient {
    var definitions: SessionModelDefinitions
    var failure: PaiError?
    private(set) var calls: [String] = []
    init(_ definitions: SessionModelDefinitions) { self.definitions = definitions }
    func fail(with error: PaiError?) { failure = error }
    func getSessionModelDefinitions() async throws -> SessionModelDefinitions { definitions }
    func revertSessionModelDefinition(family: String) async throws -> SessionModelDefinition {
        calls.append("revert \(family)")
        if let failure { throw failure }
        let row = definitions.definitions.first { $0.family == family }!
        return SessionModelDefinition(
            family: family, modelId: row.previousModelId ?? "", label: row.previousLabel ?? "",
            skippedModelId: row.modelId)
    }
    func followSessionModelDefinition(family: String) async throws -> SessionModelDefinition {
        calls.append("follow \(family)")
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
}
