import XCTest

@testable import PAIKit

final class VibeSignInTests: XCTestCase {
    private func decode(_ json: String) throws -> VibeAuth {
        try JSONDecoder().decode(VibeAuth.self, from: Data(json.utf8))
    }

    private let waiting = """
        {"known": true, "signed_in": false, "health": "signed_out", "signed_in_once": true,
         "sign_in_lost": true, "last_error": null, "checked_at": "2026-12-25T18:00:00+00:00",
         "login": {"id": "a1", "url": "https://auth.example/verify?code=ABCD1234",
                   "user_code": "ABCD1234", "expires_at": "2026-12-25T18:10:00+00:00",
                   "started_at": "2026-12-25T18:00:00+00:00"},
         "plan": null, "month_pct": null, "month_resets_at": null, "week_pct": null,
         "week_resets_at": null, "payg": null, "reported_at": null}
        """

    func testAnUnknownAgentDecodesWithoutAnAccountAndAKnownOneCarriesTheSignInFields() throws {
        XCTAssertNil(try decode(#"{"known": false}"#).account)
        let account = try XCTUnwrap(try decode(waiting).account)
        XCTAssertEqual(account.health, .signedOut)
        XCTAssertEqual(account.login?.userCode, "ABCD1234")
        XCTAssertEqual(account.signInLost, true)
    }

    func testAnOlderServersAccountWithoutSignInFieldsStillDecodes() throws {
        let account = try XCTUnwrap(try decode(#"{"known": true, "signed_in": true, "plan": "Pro"}"#).account)
        XCTAssertNil(account.login)
        XCTAssertNil(account.signInLost)
        XCTAssertFalse(VibeSignInPredicates.isLost(account))
    }

    /// The lost verdict is the agent's: a signed-out account the agent has not called lost never
    /// raises the prompt, whatever `signedIn` says.
    func testTheLostPromptReadsTheServedFieldAndNothingElse() {
        XCTAssertFalse(VibeSignInPredicates.isLost(VibeAccount(signedIn: false, signedInOnce: true)))
        XCTAssertTrue(VibeSignInPredicates.isLost(VibeAccount(signedIn: false, signInLost: true)))
        XCTAssertFalse(VibeSignInPredicates.isLost(nil))
    }

    func testASessionIsBlockedOnlyOnAMistralPlanRouteOfAnAccountThatNeedsSignIn() {
        let out = VibeAccount(signedIn: false)
        let plan = SessionModelInfo(id: "vibe:large", effortLevels: [], billing: "mistral_plan")
        let api = SessionModelInfo(id: "vibe:kimi", effortLevels: [], billing: "api")
        XCTAssertTrue(VibeSignInPredicates.sessionNeedsSignIn(model: "vibe:large", models: [plan], account: out))
        // Mistral routes leave the catalogue while the sign-in is not ok.
        XCTAssertTrue(VibeSignInPredicates.sessionNeedsSignIn(model: "vibe:large", models: [], account: out))
        XCTAssertFalse(VibeSignInPredicates.sessionNeedsSignIn(model: "vibe:kimi", models: [api], account: out))
        XCTAssertFalse(VibeSignInPredicates.sessionNeedsSignIn(model: "opus", models: [], account: out))
        XCTAssertFalse(
            VibeSignInPredicates.sessionNeedsSignIn(
                model: "vibe:large", models: [plan], account: VibeAccount(signedIn: true)))
        XCTAssertFalse(VibeSignInPredicates.sessionNeedsSignIn(model: "vibe:large", models: [], account: nil))
    }

    /// An agent that names its plan routes decides alone: an API-billed route is never blamed on
    /// the Mistral sign-in, even when the catalogue lost it, and a plan route is, offered or not.
    func testTheSessionBannerFollowsThePlanModelsTheAgentNames() {
        let out = VibeAccount(signedIn: false, planModels: ["vibe:large"])
        let planOffered = SessionModelInfo(id: "vibe:large", effortLevels: [], billing: "mistral_plan")
        XCTAssertTrue(VibeSignInPredicates.sessionNeedsSignIn(model: "vibe:large", models: [], account: out))
        XCTAssertTrue(VibeSignInPredicates.sessionNeedsSignIn(model: "vibe:large", models: [planOffered], account: out))
        XCTAssertFalse(VibeSignInPredicates.sessionNeedsSignIn(model: "vibe:kimi", models: [], account: out))
        let probeFailed = VibeAccount(signedIn: false, planModels: [])
        XCTAssertFalse(VibeSignInPredicates.sessionNeedsSignIn(model: "vibe:large", models: [], account: probeFailed))
        let signedIn = VibeAccount(signedIn: true, planModels: ["vibe:large"])
        XCTAssertFalse(VibeSignInPredicates.sessionNeedsSignIn(model: "vibe:large", models: [], account: signedIn))
    }

    func testTheAppWidePromptStandsDownWhileASessionBannerShows() {
        let lost = VibeAccount(signedIn: false, signInLost: true)
        XCTAssertTrue(VibeSignInPredicates.promptShows(account: lost, sessionBannerShown: false))
        XCTAssertFalse(VibeSignInPredicates.promptShows(account: lost, sessionBannerShown: true))
        XCTAssertFalse(
            VibeSignInPredicates.promptShows(account: VibeAccount(signedIn: false), sessionBannerShown: false))
    }

    func testAnApprovedAttemptStillFinishingOffersNoControls() throws {
        let json = waiting.replacingOccurrences(of: #""started_at":"#, with: #""finishing": true, "started_at":"#)
        let account = try XCTUnwrap(try decode(json).account)
        XCTAssertEqual(account.login?.finishing, true)
        XCTAssertEqual(VibeSignInPredicates.actionState(account: account, busy: false), .finishing)
        XCTAssertEqual(VibeSignInPredicates.pollInterval(account), VibeSignInPredicates.activePollNanos)
    }

    /// An account the agent has not judged (health null) offers no sign-in and claims nothing:
    /// starting a code there would run on a machine that may be signed in.
    @MainActor
    func testAnUnjudgedAccountOffersNoSignInAndStartsNone() async throws {
        let unjudged = try XCTUnwrap(try decode(#"{"known": true, "signed_in": false, "health": null}"#).account)
        XCTAssertTrue(VibeSignInPredicates.isChecking(unjudged))
        XCTAssertEqual(VibeSignInPredicates.actionState(account: unjudged, busy: false), .checking)
        XCTAssertEqual(VibeAccountPresenter.signedOutText(unjudged), VibeAccountPresenter.checkingText)
        XCTAssertFalse(VibeSignInPredicates.isLost(unjudged))
        XCTAssertFalse(VibeSignInPredicates.isChecking(VibeAccount(signedIn: false, health: .signedOut)))
        XCTAssertFalse(VibeSignInPredicates.isChecking(VibeAccount(signedIn: true)))

        let api = ScriptedVibeAuthApi()
        let store = VibeAccountStore(api: api)
        api.next = .success(try decode(#"{"known": true, "signed_in": false}"#))
        await store.refresh()
        await store.startLogin()
        XCTAssertEqual(api.starts, 0)
        // The re-read finds a judged account: only then does a start go out.
        api.next = .success(try decode(#"{"known": true, "signed_in": false, "health": "signed_out"}"#))
        await store.startLogin()
        XCTAssertEqual(api.starts, 1)
    }

    func testTheBlockOffersWhatTheAccountAllows() throws {
        let attempt = try XCTUnwrap(try decode(waiting).account)
        let login = try XCTUnwrap(attempt.login)
        XCTAssertEqual(VibeSignInPredicates.actionState(account: attempt, busy: false), .waiting(login))
        let out = VibeAccount(signedIn: false, health: .signedOut)
        XCTAssertEqual(VibeSignInPredicates.actionState(account: out, busy: false), .signIn)
        XCTAssertEqual(VibeSignInPredicates.actionState(account: out, busy: true), .starting)
        XCTAssertEqual(VibeSignInPredicates.actionState(account: VibeAccount(signedIn: true), busy: false), .signedIn)
        XCTAssertEqual(VibeSignInPredicates.pollInterval(attempt), VibeSignInPredicates.activePollNanos)
        XCTAssertEqual(VibeSignInPredicates.pollInterval(out), VibeSignInPredicates.idlePollNanos)
    }

    func testTheCodeShowsItsRemainingValidity() throws {
        let login = try XCTUnwrap(try decode(waiting).account?.login)
        let start = try XCTUnwrap(IsoTimestamp.date(from: login.startedAt))
        XCTAssertEqual(VibeSignInPredicates.validityText(login, now: start), "Valid for 10 min")
        XCTAssertEqual(VibeSignInPredicates.validityText(login, now: start.addingTimeInterval(540)), "Valid for 1 min")
        XCTAssertEqual(
            VibeSignInPredicates.validityText(login, now: start.addingTimeInterval(590)), "Valid for under a minute")
        XCTAssertEqual(VibeSignInPredicates.validityText(login, now: start.addingTimeInterval(600)), "Expired")
    }

    @MainActor
    func testTheStoreTakesTheAnswerOfEachActionAndKeepsTheLastOnAFailedRead() async throws {
        let api = ScriptedVibeAuthApi()
        let store = VibeAccountStore(api: api)
        api.next = .success(try decode(waiting))
        await store.startLogin()
        XCTAssertEqual(store.account?.login?.id, "a1")
        api.next = .failure(URLError(.notConnectedToInternet))
        await store.refresh()
        XCTAssertEqual(store.account?.login?.id, "a1")
        await store.cancelLogin()
        XCTAssertEqual(store.actionError, "Could not cancel the sign-in")
        api.next = .success(try decode(#"{"known": false}"#))
        await store.refresh()
        XCTAssertNil(store.account)
    }

    /// Every screen reloads its model catalogue when this counter moves: it counts a flip between
    /// signed in and not, and nothing else (a first answer, a poll that changes nothing).
    @MainActor
    func testTheSignInRevisionCountsOnlyFlipsOfSignedIn() async throws {
        let api = ScriptedVibeAuthApi()
        let store = VibeAccountStore(api: api)
        api.next = .success(try decode(#"{"known": true, "signed_in": false, "health": "signed_out"}"#))
        await store.refresh()
        await store.refresh()
        XCTAssertEqual(store.signInRevision, 0)
        api.next = .success(try decode(#"{"known": true, "signed_in": true}"#))
        await store.refresh()
        XCTAssertEqual(store.signInRevision, 1)
        await store.refresh()
        XCTAssertEqual(store.signInRevision, 1)
        api.next = .success(try decode(#"{"known": true, "signed_in": false, "health": "signed_out"}"#))
        await store.startLogin()
        XCTAssertEqual(store.signInRevision, 2)
    }
}

private final class ScriptedVibeAuthApi: VibeAccountApiClient, @unchecked Sendable {
    var next: Result<VibeAuth, Error> = .failure(URLError(.badURL))
    func getSessionModels() async throws -> SessionModelsResponse { throw URLError(.badURL) }
    func getVibeAuth() async throws -> VibeAuth { try next.get() }
    var starts = 0
    func startVibeLogin() async throws -> VibeAuth {
        starts += 1
        return try next.get()
    }
    func cancelVibeLogin() async throws -> VibeAuth { try next.get() }
    func vibeLogout() async throws -> VibeAuth { try next.get() }
}
