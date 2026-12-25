import XCTest

@testable import PAIKit

/// A model entry of another engine is handled by the capability fields it carries, never by its
/// engine name; a server that sends none of them keeps the rules the Hermes-only build had.
@MainActor
final class VibeModelEntryTests: XCTestCase {
    private static let responseJson = """
        {"models":[
          {"id":"sonnet","label":"Sonnet","effort_levels":["low"],"engine":"claude","needs_claude":true,
           "can_compact":true,"can_fork":true,"no_memory_ok":true,"billing":"claude_plan","session_types":null},
          {"id":"vibe:large","label":"Vibe · Large","effort_levels":["off","low","medium","high"],
           "engine":"vibe","needs_claude":false,"can_compact":true,"can_fork":false,"no_memory_ok":false,
           "billing":"mistral_plan","session_types":["custom","home"]},
          {"id":"future:x","label":"Future","effort_levels":[],"engine":"future","needs_claude":false,
           "can_compact":false,"can_fork":false,"no_memory_ok":false,"billing":"someday","session_types":["home"]}
        ],
        "vibe_account":{"signed_in":true,"plan":"Pro","month_pct":12.5,"month_resets_at":"2027-01-31T00:00:00Z",
          "week_pct":40.0,"week_resets_at":"2027-01-04T09:00:00Z","payg":false,
          "reported_at":"2026-12-27T10:00:00+00:00"},
        "default_model":"sonnet","fast_default_model":"sonnet","fast_default_thinking":"low"}
        """

    private func served() throws -> SessionModelsResponse {
        try JSONDecoder().decode(SessionModelsResponse.self, from: Data(Self.responseJson.utf8))
    }

    private func makeStore(models: [SessionModelInfo]) async -> CreateSessionStore {
        let api = FakeCreateSessionApi()
        await api.setSessionModelsResult(.success(models))
        let store = CreateSessionStore(machines: MachineStore(api: FakeMachineDirectoryApi()), api: api)
        await store.start()
        return store
    }

    private func signedOut() -> ClaudeAuth {
        ClaudeAuth(
            known: true, loggedIn: false, health: nil, subscription: nil,
            accessExpiresAt: nil, refreshExpiresAt: nil, login: nil, lastError: nil, reportedAt: nil)
    }

    func testTheServedFieldsAndAnEngineThisBuildDoesNotKnowDecode() async throws {
        let response = try served()
        let vibe = try XCTUnwrap(response.models.first { $0.id == "vibe:large" })
        XCTAssertEqual(vibe.engine, "vibe")
        XCTAssertEqual(vibe.billing, "mistral_plan")
        XCTAssertEqual(vibe.effortLevels, ["off", "low", "medium", "high"])
        let future = try XCTUnwrap(response.models.first { $0.id == "future:x" })
        XCTAssertTrue(future.isOtherEngine)
        XCTAssertFalse(future.needsClaudeSignIn)
        XCTAssertEqual(response.vibeAccount?.plan, "Pro")
        XCTAssertEqual(response.vibeAccount?.weekPct, 40.0)
    }

    func testAServerWithoutTheFieldsDecodesAndAnswersAsBefore() async throws {
        let json =
            #"{"models":[{"id":"hermes:kimi","effort_levels":[]},{"id":"opus","effort_levels":["low"]}],"#
            + #""fast_default_model":"sonnet","fast_default_thinking":"low"}"#
        let response = try JSONDecoder().decode(SessionModelsResponse.self, from: Data(json.utf8))
        XCTAssertNil(response.vibeAccount)
        let hermes = response.models[0]
        XCTAssertFalse(hermes.statesCapabilities)
        XCTAssertFalse(hermes.needsClaudeSignIn)
        XCTAssertFalse(hermes.supportsCompact)
        XCTAssertFalse(hermes.supportsFork)
        XCTAssertFalse(hermes.allowsNoMemory)
        XCTAssertTrue(hermes.fits(sessionType: "home"))
        XCTAssertFalse(hermes.fits(sessionType: "fast"))
        XCTAssertTrue(response.models[1].needsClaudeSignIn)
        XCTAssertTrue(response.models[1].fits(sessionType: "fast"))
    }

    func testANullVibeAccountReadsAsNone() async throws {
        let json =
            #"{"models":[],"vibe_account":null,"fast_default_model":"sonnet","fast_default_thinking":"low"}"#
        XCTAssertNil(try JSONDecoder().decode(SessionModelsResponse.self, from: Data(json.utf8)).vibeAccount)
    }

    func testAVibeEntryStartsSignedOutOnTheTypesItNamesAndOnTheVmOnly() async throws {
        let store = await makeStore(models: try served().models)
        store.selectSessionType("home")
        XCTAssertEqual(store.pickerModels.map(\.id), ["sonnet", "vibe:large", "future:x"])

        store.selectModel("vibe:large")
        XCTAssertFalse(store.signInBlocksStart(signedOut()))
        store.selectModel("sonnet")
        XCTAssertTrue(store.signInBlocksStart(signedOut()))

        store.selectSessionType("fast")
        XCTAssertEqual(store.pickerModels.map(\.id), ["sonnet"])

        store.selectSessionType("home")
        store.selectMachine("laptop")
        XCTAssertEqual(store.pickerModels.map(\.id), ["sonnet"])
    }

    func testSwitchingMachineOrTypeDropsAChoiceThatIsNoLongerOffered() async throws {
        let store = await makeStore(models: try served().models)
        store.selectSessionType("custom")
        store.selectModel("vibe:large")
        store.selectSessionType("home")
        XCTAssertEqual(store.selectedModel, "vibe:large")

        store.selectMachine("laptop")
        XCTAssertNil(store.selectedModel)
    }

    func testNoMemoryDisablesAnEntryThatCannotRunItAndDropsAChosenOne() async throws {
        let store = await makeStore(models: try served().models)
        store.selectSessionType("home")
        store.selectModel("vibe:large")
        store.selectNoMemory(true)
        XCTAssertNil(store.selectedModel)
        let disabled = store.pickerModels.filter(store.isModelDisabled).map(\.id)
        XCTAssertEqual(disabled, ["vibe:large", "future:x"])
    }

    func testAnEntryWithNoSessionTypeListRunsInEveryTypeAsTheServerSaysSo() async {
        let entry = SessionModelInfo(
            id: "vibe:any", effortLevels: [], engine: "vibe", needsClaude: false, canCompact: true, canFork: false,
            noMemoryOk: false, sessionTypes: nil)
        XCTAssertFalse(entry.restrictsSessionTypes)
        XCTAssertTrue(entry.fits(sessionType: "fast"))
    }

    func testCompactAndForkReadTheEntryNotTheEngineName() async throws {
        let models = try served().models
        let vibe = SessionFixture.make(claudeSessionId: "c", model: "vibe:large")
        XCTAssertTrue(SessionCompactAndClose.isAvailable(for: vibe, models: models))
        XCTAssertFalse(MessageFork.isOffered(for: vibe, models: models))
        XCTAssertTrue(
            MessageFork.isOffered(for: SessionFixture.make(claudeSessionId: "c", model: "sonnet"), models: models))

        let odd = [
            SessionModelInfo(id: "sonnet", effortLevels: [], engine: "claude", canCompact: false, canFork: false)
        ]
        let claude = SessionFixture.make(claudeSessionId: "c", model: "sonnet")
        XCTAssertFalse(SessionCompactAndClose.isAvailable(for: claude, models: odd))
        XCTAssertFalse(MessageFork.isOffered(for: claude, models: odd))
    }

    func testASessionOnAVibeModelTheCatalogueDoesNotListOffersNeitherCompactNorFork() async {
        let vibe = SessionFixture.make(claudeSessionId: "c", model: "vibe:large")
        XCTAssertFalse(SessionCompactAndClose.isAvailable(for: vibe))
        XCTAssertFalse(MessageFork.isOffered(for: vibe))
    }

    func testARunningSessionsPickerListsARouteOnlyWhereTheSessionMayMoveToIt() async throws {
        let models = try served().models
        func ids(_ session: Session) -> [String] {
            SessionModelSwitch.switchableModels(models, for: session).map(\.id)
        }
        XCTAssertEqual(ids(SessionFixture.make(sessionType: "home")), ["sonnet", "vibe:large", "future:x"])
        XCTAssertEqual(ids(SessionFixture.make(sessionType: "fast")), ["sonnet"])
        XCTAssertEqual(ids(SessionFixture.make(sessionType: "home", agent: "laptop")), ["sonnet"])
    }

    func testAVibeSessionIsLabelledByItsEntryThenByItsRoute() async throws {
        let session = SessionFixture.make(model: "vibe:large")
        XCTAssertEqual(SessionModelSwitch.aliasLabel("vibe:large"), "Vibe · Large")
        XCTAssertEqual(SessionModelSwitch.badgeLabel(session, live: nil), "Vibe · Large")
        let catalog = SessionModelCatalog(models: [
            SessionModelInfo(id: "vibe:large", effortLevels: [], label: "Vibe · Large (plan)")
        ])
        XCTAssertEqual(SessionModelSwitch.badgeLabel(session, live: nil, catalog: catalog), "Vibe · Large (plan)")
    }

    func testThePlanLineSaysWhatIsKnownAndNeverInventsZero() async throws {
        let account = try XCTUnwrap(try served().vibeAccount)
        XCTAssertEqual(VibeAccountPresenter.signInText(account), "Signed in · Pro")
        XCTAssertEqual(
            VibeAccountPresenter.usageText(pct: account.weekPct, resetsAt: account.weekResetsAt),
            "40% used · resets Mon 10:00")
        XCTAssertEqual(VibeAccountPresenter.planReadNote(account), "Plan read 27 Dec, 11:00")
        XCTAssertEqual(VibeAccountPresenter.usageText(pct: nil, resetsAt: nil), "Not read yet")
        XCTAssertEqual(VibeAccountPresenter.paygText(nil), "Unknown")
        XCTAssertTrue(VibeAccountPresenter.isNearlySpent(85))
        XCTAssertFalse(VibeAccountPresenter.isNearlySpent(nil))
        XCTAssertEqual(
            VibeAccountPresenter.planReadNote(VibeAccount(signedIn: true)), "No session has read the plan yet")
    }

    func testTheStoreHoldsTheAccountTheServerSendsAndKeepsItWhenAReadFails() async throws {
        let api = FakeVibeAccountApi(result: .success(try served()))
        let store = VibeAccountStore(api: api)
        await store.load()
        XCTAssertEqual(store.account?.plan, "Pro")
        api.result = .failure(URLError(.notConnectedToInternet))
        await store.load()
        XCTAssertEqual(store.account?.plan, "Pro")
    }
}

private final class FakeVibeAccountApi: VibeAccountApiClient, @unchecked Sendable {
    var result: Result<SessionModelsResponse, Error>
    init(result: Result<SessionModelsResponse, Error>) { self.result = result }
    func getSessionModels() async throws -> SessionModelsResponse { try result.get() }
    func getVibeAuth() async throws -> VibeAuth { throw URLError(.badURL) }
    func startVibeLogin() async throws -> VibeAuth { throw URLError(.badURL) }
    func cancelVibeLogin() async throws -> VibeAuth { throw URLError(.badURL) }
    func vibeLogout() async throws -> VibeAuth { throw URLError(.badURL) }
}
