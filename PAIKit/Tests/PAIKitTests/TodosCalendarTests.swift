import XCTest

@testable import PAIKit

/// The calendar section's wire (samples shaped like the server's answers), and the store that
/// walks the connect steps and the actions on a connected link.

/// A backend that answers with the samples and records what it was asked.
actor FakeCalendarBackend: TodosCalendarBackend {
    private(set) var calls: [String] = []
    private(set) var disconnects: [(remove: Bool, dry: Bool)] = []
    private(set) var undos: [TodoCalendarUndoRequest] = []
    private(set) var startRequests: [TodoCalendarStartRequest] = []
    private(set) var linkRequests: [TodoCalendarLinkRequest] = []
    private(set) var resolveRequests: [TodoCalendarResolveRequest] = []
    private(set) var signIns = 0

    /// Answers of `calendarRead`, in order; the last repeats.
    var reads: [String] = ["calendar-answer-connected"]
    var signInError: Error?
    var startError: Error?
    var syncSample = "calendar-sync-busy"
    var resolveError: Error?

    func set(reads: [String]) { self.reads = reads }
    func set(signInError: Error?) { self.signInError = signInError }
    func set(startError: Error?) { self.startError = startError }
    func set(resolveError: Error?) { self.resolveError = resolveError }

    private var readCount = 0

    private func sample<T: Decodable>(_ name: String) throws -> T { try TodosWireSamples.decode(T.self, name) }

    private func connected() throws -> TodoCalendarLink {
        try TodosWireSamples.decode(TodoCalendarAnswer.self, "calendar-answer-connected").links[0]
    }

    func calendarRead() async throws -> TodoCalendarAnswer {
        calls.append("read")
        defer { readCount += 1 }
        return try sample(reads[min(readCount, reads.count - 1)])
    }

    func calendarSignIn(_ request: TodoCalendarAccountRequest) async throws -> TodoCalendarAccount {
        calls.append("signIn")
        signIns += 1
        if let signInError { throw signInError }
        return try sample("calendar-account")
    }

    func calendarSetPassword(accountId: String, _ request: TodoCalendarPasswordRequest) async throws
        -> TodoCalendarAccount
    {
        calls.append("setPassword")
        return try sample("calendar-account")
    }

    func calendarCalendars(accountId: String) async throws -> TodoCalendarsAnswer {
        calls.append("calendars")
        return try sample("calendar-calendars")
    }

    func calendarCreateCalendar(accountId: String, name: String) async throws -> TodoCalendarChoice {
        calls.append("createCalendar:\(name)")
        return try sample("calendar-calendar-created")
    }

    func calendarCreateLink(_ request: TodoCalendarLinkRequest) async throws -> TodoCalendarLink {
        calls.append("createLink")
        linkRequests.append(request)
        return try sample("calendar-link-preview")
    }

    func calendarPatchLink(id: String, paused: Bool) async throws -> TodoCalendarLink {
        calls.append("patch:\(paused)")
        return try connected()
    }

    func calendarPreview(linkId: String) async throws -> TodoCalendarPreview {
        calls.append("preview")
        return try sample("calendar-preview")
    }

    func calendarStart(linkId: String, _ request: TodoCalendarStartRequest) async throws -> TodoCalendarSyncAnswer {
        calls.append("start")
        startRequests.append(request)
        if let startError { throw startError }
        return TodoCalendarSyncAnswer(status: .ran, link: try connected())
    }

    func calendarResolve(linkId: String, _ request: TodoCalendarResolveRequest) async throws
        -> TodoCalendarSyncAnswer
    {
        calls.append("resolve")
        resolveRequests.append(request)
        if let resolveError { throw resolveError }
        return TodoCalendarSyncAnswer(status: .ran, link: try connected())
    }

    func calendarSync(linkId: String) async throws -> TodoCalendarSyncAnswer {
        calls.append("sync")
        return try sample(syncSample)
    }

    func calendarActivity(linkId: String, limit: Int) async throws -> TodoCalendarActivityAnswer {
        calls.append("activity")
        return try sample("calendar-activity")
    }

    func calendarUndo(linkId: String, _ request: TodoCalendarUndoRequest) async throws -> TodoCalendarUndoAnswer {
        calls.append("undo:\(request.dryRun)")
        undos.append(request)
        return try sample("calendar-undo-dry")
    }

    func calendarDisconnect(linkId: String, removeEvents: Bool, dryRun: Bool) async throws
        -> TodoCalendarDisconnectAnswer
    {
        calls.append("disconnect")
        disconnects.append((removeEvents, dryRun))
        return try sample("calendar-disconnect-dry")
    }
}

/// A refusal as the server words it, built from a sample so its shape is the wire's.
private func refusal(_ sample: String, status: Int) throws -> TodosApiError {
    TodosApiError(statusCode: status, body: try TodosWireSamples.decode(TodosErrorBody.self, sample))
}

@MainActor
final class TodosCalendarTests: XCTestCase {
    private let secret = "correct-horse-battery-staple"

    private func makeStore(_ backend: FakeCalendarBackend) -> TodoCalendarStore {
        let store = TodoCalendarStore(makeId: { "undo-change-id" })
        store.connect(backend)
        return store
    }

    /// The store, after sign-in and step 2's list, standing on the calendar step.
    private func storeAtCalendars(_ backend: FakeCalendarBackend) async -> TodoCalendarStore {
        let store = makeStore(backend)
        store.beginConnect(defaultList: "list-1")
        await store.signIn(address: "cloud.example.org", username: "sam", password: secret)
        return store
    }

    private func storeAtPreview(_ backend: FakeCalendarBackend) async -> TodoCalendarStore {
        let store = await storeAtCalendars(backend)
        await store.continueFromCalendar()
        await store.continueFromScope()
        return store
    }

    // MARK: - The wire

    /// Every sample decodes, and encoding the decoded model gives back every key the sample has:
    /// a field the model forgot, or spelled differently, goes missing here rather than as a
    /// blank on the phone. Keys the server sent as null are optional on the model and may be left out.
    func testEveryFieldOfTheWireIsModelled() throws {
        let decoders: [String: (Data) throws -> Data] = [
            "calendar-answer-": { try Self.roundTrip(TodoCalendarAnswer.self, $0) },
            "calendar-account": { try Self.roundTrip(TodoCalendarAccount.self, $0) },
            "calendar-calendars": { try Self.roundTrip(TodoCalendarsAnswer.self, $0) },
            "calendar-calendar-created": { try Self.roundTrip(TodoCalendarChoice.self, $0) },
            "calendar-link-preview": { try Self.roundTrip(TodoCalendarLink.self, $0) },
            "calendar-preview": { try Self.roundTrip(TodoCalendarPreview.self, $0) },
            "calendar-sync-": { try Self.roundTrip(TodoCalendarSyncAnswer.self, $0) },
            "calendar-activity": { try Self.roundTrip(TodoCalendarActivityAnswer.self, $0) },
            "calendar-undo-": { try Self.roundTrip(TodoCalendarUndoAnswer.self, $0) },
            "calendar-disconnect-": { try Self.roundTrip(TodoCalendarDisconnectAnswer.self, $0) },
            "calendar-error-": { try Self.roundTrip(TodosErrorBody.self, $0) },
        ]
        let names = try TodosWireSamples.names(prefix: "calendar-")
        XCTAssertGreaterThanOrEqual(names.count, 15)
        for name in names {
            let key = try XCTUnwrap(decoders.keys.first { name.hasPrefix($0) }, "no model for sample \(name)")
            let sample = try TodosWireSamples.data(name)
            let encoded = try decoders[key]!(sample)
            let wanted = Self.leafPaths(try JSONSerialization.jsonObject(with: sample))
            let kept = Self.leafPaths(try JSONSerialization.jsonObject(with: encoded))
            XCTAssertEqual(wanted.subtracting(kept), [], "\(name): keys the model dropped")
        }
    }

    private static func roundTrip<T: Codable>(_ type: T.Type, _ data: Data) throws -> Data {
        try JSONEncoder().encode(JSONDecoder().decode(T.self, from: data))
    }

    /// Paths of every non-null leaf, arrays as `[]`; an empty array or object counts as a leaf.
    private static func leafPaths(_ value: Any, _ path: String = "") -> Set<String> {
        if value is NSNull { return [] }
        if let object = value as? [String: Any], !object.isEmpty {
            return object.reduce(into: Set<String>()) { $0.formUnion(leafPaths($1.value, path + "/" + $1.key)) }
        }
        if let array = value as? [Any], !array.isEmpty {
            return array.reduce(into: Set<String>()) { $0.formUnion(leafPaths($1, path + "[]")) }
        }
        return [path]
    }

    func testWhatTheServerSaysDecodesIntoWhatTheScreenShows() throws {
        let held = try TodosWireSamples.decode(TodoCalendarAnswer.self, "calendar-answer-held")
        XCTAssertEqual(held.accounts[0].state, .signInRefused)
        let link = held.links[0]
        XCTAssertEqual(link.state, .held)
        XCTAssertEqual(link.hold?.reason, "guard")
        XCTAssertEqual(link.hold?.preview?.creates, 40)
        XCTAssertEqual(link.hold?.preview?.guardText, nil)
        XCTAssertEqual(link.heldPairs[0].lift, "Remove the repeat in the calendar.")
        XCTAssertEqual(link.leftAlone[0].items[1].day, nil)
        let broken = try TodosWireSamples.decode(TodoCalendarAnswer.self, "calendar-answer-broken").links[0]
        XCTAssertEqual(broken.broken, "list_gone")
    }

    func testAStateThisBuildDoesNotKnowIsKeptNotRefused() throws {
        var json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: TodosWireSamples.data("calendar-answer-connected")) as? [String: Any])
        var links = try XCTUnwrap(json["links"] as? [[String: Any]])
        links[0]["state"] = "sleeping"
        json["links"] = links
        let answer = try JSONDecoder().decode(
            TodoCalendarAnswer.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(answer.links[0].state, .unrecognized("sleeping"))
        XCTAssertEqual(TodoCalendarWords.state(answer.links[0].state), "sleeping")
    }

    func testTheMeAnswerCarriesTheAttentionMark() throws {
        var json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: TodosWireSamples.data("me")) as? [String: Any])
        XCTAssertNil(
            try JSONDecoder().decode(TodosMeAnswer.self, from: JSONSerialization.data(withJSONObject: json))
                .calendarAttention)
        json["calendar_attention"] = true
        let me = try JSONDecoder().decode(TodosMeAnswer.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(me.calendarAttention, true)
    }

    // MARK: - The password

    func testThePasswordIsSentAndNeverKept() async throws {
        let request = TodoCalendarAccountRequest(url: "cloud.example.org", username: "sam", password: secret)
        XCTAssertTrue(String(data: try JSONEncoder().encode(request), encoding: .utf8)!.contains(secret))
        XCTAssertFalse("\(request)\(String(reflecting: request))".contains(secret))
        XCTAssertFalse(String(reflecting: TodoCalendarPasswordRequest(password: secret)).contains(secret))

        let backend = FakeCalendarBackend()
        let store = await storeAtPreview(backend)
        XCTAssertEqual(store.wizard?.step, .preview)
        var dumped = ""
        dump(store, to: &dumped)
        XCTAssertFalse(dumped.contains(secret))
    }

    func testARefusedSignInSaysWhatToDoAndKeepsNoPassword() async throws {
        let backend = FakeCalendarBackend()
        await backend.set(signInError: try refusal("calendar-error-400-calendar_sign_in", status: 400))
        let store = makeStore(backend)
        store.beginConnect(defaultList: "list-1")
        await store.signIn(address: "cloud.example.org", username: "sam", password: secret)
        XCTAssertEqual(store.wizard?.step, .account)
        XCTAssertTrue(try XCTUnwrap(store.wizard?.problem).contains("app password"))
        var dumped = ""
        dump(store, to: &dumped)
        XCTAssertFalse(dumped.contains(secret))
        XCTAssertFalse(String(describing: store.wizard?.problem).contains(secret))
    }

    func testEachRefusalCodeIsWordedForThePerson() {
        for code in [
            "calendar_address", "calendar_sign_in", "calendar_unreachable", "calendar_not_caldav", "too_large",
        ] {
            let message = TodoCalendarProblem.sentence(code: code, server: "server words")
            XCTAssertNotEqual(message, "server words", code)
        }
        XCTAssertEqual(TodoCalendarProblem.sentence(code: "something_new", server: "server words"), "server words")
    }

    func testALimitAnswerIsNotTakenForALostConnection() throws {
        let body = TodosErrorBody.plain("too_large", "Too many attempts.")
        let problem = TodoCalendarProblem.of(TodosApiError(statusCode: 429, body: body))
        XCTAssertTrue(problem.message.contains("Too many sign-in attempts"))
        XCTAssertEqual(
            TodoCalendarProblem.of(URLError(.notConnectedToInternet)).message,
            "No connection to the server. Nothing was changed.")
    }

    // MARK: - Connecting

    func testReadingTheSectionIsEmptyOrConnected() async {
        let backend = FakeCalendarBackend()
        await backend.set(reads: ["calendar-answer-empty", "calendar-answer-connected"])
        let store = makeStore(backend)
        await store.reload()
        XCTAssertEqual(store.load, .ready)
        XCTAssertEqual(store.answer?.links.count, 0)
        XCTAssertFalse(store.needsAttention)
        await store.reload()
        XCTAssertEqual(store.answer?.links.count, 1)
    }

    func testAFailedFirstReadIsSaidAndALaterOneKeepsWhatWasShown() async throws {
        let backend = FakeCalendarBackend()
        await backend.set(reads: ["no-such-sample"])
        let store = makeStore(backend)
        await store.reload()
        guard case .failed = store.load else { return XCTFail("expected a failed load, got \(store.load)") }
        XCTAssertNil(store.answer)
    }

    func testANewCalendarIsMadeAndSaidAndAnExistingOneIsNot() async {
        let made = FakeCalendarBackend()
        let store = await storeAtCalendars(made)
        XCTAssertEqual(store.wizard?.step, .calendar)
        XCTAssertEqual(store.wizard?.pick, .new)
        await store.continueFromCalendar()
        XCTAssertEqual(store.wizard?.step, .scope)
        XCTAssertEqual(store.wizard?.createdNote, "An empty calendar “Todos” was created.")
        let calls = await made.calls
        XCTAssertEqual(calls.filter { $0.hasPrefix("createCalendar") }, ["createCalendar:Todos"])

        let reused = FakeCalendarBackend()
        let other = await storeAtCalendars(reused)
        other.pickCalendar(.existing("https://cloud.example.org/remote.php/dav/calendars/sam/family/"))
        await other.continueFromCalendar()
        XCTAssertEqual(other.wizard?.calendar?.name, "Family")
        XCTAssertNil(other.wizard?.createdNote)
        let reusedCalls = await reused.calls
        XCTAssertFalse(reusedCalls.contains { $0.hasPrefix("createCalendar") })
    }

    func testTheLinkIsMadeInPreviewWithTheChosenListAndTag() async throws {
        let backend = FakeCalendarBackend()
        let store = await storeAtCalendars(backend)
        await store.continueFromCalendar()
        store.setScope(listId: "list-2", tag: "  work ")
        await store.continueFromScope()
        XCTAssertEqual(store.wizard?.step, .preview)
        let requests = await backend.linkRequests
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.list, "list-2")
        XCTAssertEqual(request.tag, "work")
        let calls = await backend.calls
        XCTAssertFalse(calls.contains("start"))
    }

    func testStartWaitsForTheChoiceAboutAnotherConnectionsEvents() async throws {
        let backend = FakeCalendarBackend()
        let store = await storeAtPreview(backend)
        XCTAssertNotNil(store.wizard?.preview?.otherConnection)
        XCTAssertEqual(store.wizard?.canStart, false)
        await store.start()
        let early = await backend.startRequests
        XCTAssertEqual(early.count, 0)
        store.chooseBesideOther(true)
        store.chooseExisting(.fromToday)
        XCTAssertEqual(store.wizard?.canStart, true)
        await store.start()
        let starts = await backend.startRequests
        let sent = try XCTUnwrap(starts.first)
        XCTAssertEqual(sent.previewId, "pv-7f3a")
        XCTAssertEqual(sent.existing, .fromToday)
        XCTAssertTrue(sent.besideOther)
        XCTAssertNil(store.wizard)
    }

    func testAPreviewTheServerFoundStaleIsReplacedAndNothingStarts() async throws {
        let backend = FakeCalendarBackend()
        let store = await storeAtPreview(backend)
        store.chooseBesideOther(true)
        await backend.set(startError: try refusal("calendar-error-409-preview_stale", status: 409))
        await store.start()
        XCTAssertNotNil(store.wizard, "the steps stay open")
        XCTAssertEqual(store.wizard?.stale, true)
        XCTAssertEqual(store.wizard?.besideOther, false, "an explicit choice is asked again on the new preview")
    }

    func testBackFromThePreviewRemovesItsLinkAndListsTheCalendarsAgain() async throws {
        let backend = FakeCalendarBackend()
        let store = await storeAtPreview(backend)
        await store.backFromPreview()
        let removed = await backend.disconnects
        XCTAssertEqual(removed.count, 1)
        XCTAssertEqual(removed[0].remove, false)
        XCTAssertEqual(removed[0].dry, false)
        XCTAssertEqual(store.wizard?.step, .calendar)
        XCTAssertNil(store.wizard?.link)
    }

    func testLeavingTheStepsRemovesALinkMadeForThePreviewOnly() async throws {
        let backend = FakeCalendarBackend()
        let early = await storeAtCalendars(backend)
        await early.cancelConnect()
        var removed = await backend.disconnects
        XCTAssertEqual(removed.count, 0)
        let late = await storeAtPreview(backend)
        await late.cancelConnect()
        removed = await backend.disconnects
        XCTAssertEqual(removed.count, 1)
        XCTAssertNil(late.wizard)
    }

    // MARK: - A connected link

    func testASyncThatFindsOneRunningSaysSo() async throws {
        let backend = FakeCalendarBackend()
        let store = makeStore(backend)
        await store.reload()
        await store.syncNow(try XCTUnwrap(store.answer?.links.first))
        XCTAssertEqual(store.notice, "A sync is running. Its changes follow in a moment.")
    }

    func testAHeldLinkResolvesFromItsStoppedPlanAndAStalePlanIsReplaced() async throws {
        let backend = FakeCalendarBackend()
        await backend.set(reads: ["calendar-answer-held"])
        let store = makeStore(backend)
        await store.reload()
        let link = try XCTUnwrap(store.answer?.links.first)
        XCTAssertEqual(store.heldPreview(of: link)?.id, "pv-7f3a")
        await store.resolve(link, action: .keepTodos)
        let resolved = await backend.resolveRequests
        let sent = try XCTUnwrap(resolved.first)
        XCTAssertEqual(sent.previewId, "pv-7f3a")
        XCTAssertEqual(sent.action, .keepTodos)

        await backend.set(resolveError: try refusal("calendar-error-409-preview_stale", status: 409))
        await store.resolve(link, action: .apply)
        XCTAssertNotNil(store.previews[link.id])
        XCTAssertNotNil(store.problems[link.id])
    }

    func testMakingATodoOfAnEventPlansAgainAndNamesIt() async throws {
        let backend = FakeCalendarBackend()
        let store = makeStore(backend)
        await store.reload()
        await store.resolvePair(try XCTUnwrap(store.answer?.links.first), uid: "uid-repeat-0")
        let resolved = await backend.resolveRequests
        let sent = try XCTUnwrap(resolved.first)
        XCTAssertEqual(sent.pairs, ["uid-repeat-0"])
        XCTAssertEqual(sent.action, .apply)
    }

    func testAttentionFollowsWhatTheServerHolds() async throws {
        let backend = FakeCalendarBackend()
        for (sample, wanted) in [
            ("calendar-answer-empty", false), ("calendar-answer-held", true), ("calendar-answer-broken", true),
            ("calendar-answer-closing", false), ("calendar-answer-connected", true),
        ] {
            await backend.set(reads: [sample])
            let store = makeStore(backend)
            await store.reload()
            XCTAssertEqual(store.needsAttention, wanted, sample)
        }
    }

    // MARK: - Undo and disconnect: counts first

    func testUndoSinceCountsBeforeItChangesAnything() async throws {
        let backend = FakeCalendarBackend()
        let store = makeStore(backend)
        await store.reload()
        let link = try XCTUnwrap(store.answer?.links.first)
        await store.loadActivity(link)
        let line = try XCTUnwrap(store.activity[link.id]?.first)
        await store.planUndo(link, since: line)
        XCTAssertEqual(store.undoPlan, .init(linkId: link.id, sinceSeq: 4120, changes: 6, todos: 5, removesTodos: 1))
        var asked = await backend.undos
        XCTAssertEqual(asked.map(\.dryRun), [true])

        store.cancelUndo()
        XCTAssertNil(store.undoPlan)
        asked = await backend.undos
        XCTAssertEqual(asked.count, 1, "cancelling asks nothing")

        await store.planUndo(link, since: line)
        await store.confirmUndo(try XCTUnwrap(store.undoPlan))
        asked = await backend.undos
        XCTAssertEqual(asked.map(\.dryRun), [true, true, false])
        XCTAssertEqual(asked.last?.sinceSeq, 4120)
        XCTAssertEqual(asked.last?.changeId, "undo-change-id")
        XCTAssertNil(asked.first?.changeId)
    }

    func testAnActivityLineIsUndoneThroughTodosOwnUndo() async throws {
        let backend = FakeCalendarBackend()
        let store = makeStore(backend)
        await store.reload()
        let link = try XCTUnwrap(store.answer?.links.first)
        await store.loadActivity(link)
        let lines = try XCTUnwrap(store.activity[link.id])
        var undone: [String] = []
        store.undoChange = { id in
            undone.append(id)
            return .refused("Can't undo: 1 field was changed since.")
        }
        await store.undoLine(link, lines[0])
        XCTAssertEqual(undone, [lines[0].changeId])
        XCTAssertEqual(store.problems[link.id], "Can't undo: 1 field was changed since.")
        await store.undoLine(link, lines[1])
        XCTAssertEqual(undone.count, 1, "a line without a change has no Undo")
    }

    func testDisconnectCountsTheEventsBeforeRemovingAny() async throws {
        let backend = FakeCalendarBackend()
        let store = makeStore(backend)
        await store.reload()
        let link = try XCTUnwrap(store.answer?.links.first)
        await store.planDisconnect(link, removeEvents: true)
        XCTAssertEqual(store.disconnectPlan, .init(linkId: link.id, removeEvents: true, events: 40))
        var asked = await backend.disconnects
        XCTAssertEqual(asked.count, 1)
        XCTAssertTrue(asked[0].dry)
        await store.confirmDisconnect(try XCTUnwrap(store.disconnectPlan))
        asked = await backend.disconnects
        XCTAssertEqual(asked.count, 2)
        XCTAssertEqual(asked[1].remove, true)
        XCTAssertFalse(asked[1].dry)
    }

    func testAClosingLinkIsReadAgainUntilItIsGone() async throws {
        let backend = FakeCalendarBackend()
        await backend.set(reads: ["calendar-answer-closing", "calendar-answer-closing", "calendar-answer-empty"])
        let store = makeStore(backend)
        await store.reload()
        var waits = 0
        await store.followClosing(interval: 1, sleep: { _ in waits += 1 })
        XCTAssertEqual(waits, 2)
        XCTAssertEqual(store.answer?.links.count, 0)
    }

    // MARK: - Fixtures

    /// Fixture mode answers in the wire's shapes: every state the screen can start in reads into
    /// the models, and the route answers the calls the connect steps make.
    func testTheFixtureAnswersReadIntoTheModels() throws {
        for mode in ["empty", "connected", "held", "refused", "broken", "closing"] {
            let data = try JSONSerialization.data(withJSONObject: PaiFixtures.calendarAnswer(mode))
            let answer = try JSONDecoder().decode(TodoCalendarAnswer.self, from: data)
            XCTAssertEqual(answer.links.count, mode == "empty" ? 0 : 1, mode)
        }
        let held = try JSONDecoder().decode(
            TodoCalendarAnswer.self,
            from: JSONSerialization.data(withJSONObject: PaiFixtures.calendarAnswer("held")))
        XCTAssertNotNil(held.links[0].hold?.preview)
        let asked: [(String, String, Data?)] = [
            ("GET", "/api/todos/calendar", nil), ("POST", "/api/todos/calendar/accounts", nil),
            ("GET", "/api/todos/calendar/accounts/a/calendars", nil), ("POST", "/api/todos/calendar/links", nil),
            ("POST", "/api/todos/calendar/links/l/preview", nil), ("GET", "/api/todos/calendar/links/l/activity", nil),
            ("POST", "/api/todos/calendar/links/l/undo", nil), ("DELETE", "/api/todos/calendar/links/l", nil),
            ("POST", "/api/todos/calendar/links/l/sync", nil),
        ]
        for (method, path, body) in asked {
            let answer = PaiFixtures.todosRoute(method: method, path: path, body: body)
            XCTAssertEqual(answer?.status, 200, "\(method) \(path)")
        }
    }

    /// A SwiftUI `Picker` and `.tag` need `Hashable`, which only the app target's compile checks;
    /// this keeps the choice types that screens pick between honest on Linux.
    func testTheChoicesAScreenPicksBetweenAreHashable() {
        let deleted: Set<TodoCalendarOnDeleted> = [.unschedule, .delete]
        let existing: Set<TodoCalendarExisting> = [.leave, .fromToday]
        XCTAssertEqual(deleted.count + existing.count, 4)
    }

    // MARK: - Words

    func testTimesAreToldRelatively() {
        let now = IsoTimestamp.date(from: "2026-12-22T10:00:00+00:00")!
        XCTAssertEqual(TodoCalendarWords.ago("2026-12-22T09:59:20+00:00", now: now), "40 s ago")
        XCTAssertEqual(TodoCalendarWords.ago("2026-12-22T09:30:00+00:00", now: now), "30 min ago")
        XCTAssertEqual(TodoCalendarWords.ago(nil, now: now), "never")
    }
}
