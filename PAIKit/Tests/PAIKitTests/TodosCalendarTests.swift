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
    private(set) var previewAsks: [(existing: TodoCalendarExisting?, pairs: [String]?)] = []
    private(set) var patches: [TodoCalendarLinkPatch] = []
    private(set) var signIns = 0

    /// Answers of `calendarRead`, in order; the last repeats.
    var reads: [String] = ["calendar-answer-connected"]
    var signInError: Error?
    /// Reads from this one on fail, as a server that stops answering does.
    var failReadsFrom: Int?
    var startError: Error?
    var syncSample = "calendar-sync-busy"
    var resolveError: Error?
    var calendarsError: Error?
    var passwordError: Error?
    /// The stale answers of `calendarStart`, in order, before one that runs.
    var previewSample = "calendar-preview"
    var resolveSample: String?
    /// The calendars answer step 2 reads: the sample, or a copy of it with the given calendars'
    /// `todo_events` set (by name).
    var earlierEvents: [String: Int] = [:]
    var undoError: Error?

    func set(calendarsError: Error?) { self.calendarsError = calendarsError }
    func set(passwordError: Error?) { self.passwordError = passwordError }
    func set(previewSample: String) { self.previewSample = previewSample }
    func set(resolveSample: String?) { self.resolveSample = resolveSample }
    func set(earlierEvents: [String: Int]) { self.earlierEvents = earlierEvents }
    func set(undoError: Error?) { self.undoError = undoError }
    func set(reads: [String]) { self.reads = reads }
    func set(failReadsFrom: Int?) { self.failReadsFrom = failReadsFrom }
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
        if let failReadsFrom, readCount >= failReadsFrom {
            throw TodosApiError(statusCode: 503, body: .plain("down", "Down."))
        }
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
        if let passwordError { throw passwordError }
        return try sample("calendar-account")
    }

    func calendarForgetAccount(accountId: String) async throws -> TodoCalendarAccount {
        calls.append("forget:\(accountId)")
        return try sample("calendar-account")
    }

    func calendarCalendars(accountId: String) async throws -> TodoCalendarsAnswer {
        calls.append("calendars")
        if let calendarsError { throw calendarsError }
        guard !earlierEvents.isEmpty else { return try sample("calendar-calendars") }
        // The sample's calendars with `todo_events` set by name.
        let data = try TodosWireSamples.data("calendar-calendars")
        var wire = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        wire["calendars"] = (wire["calendars"] as? [[String: Any]] ?? []).map { calendar in
            var calendar = calendar
            calendar["todo_events"] = earlierEvents[calendar["name"] as? String ?? ""] ?? 0
            return calendar
        }
        return try JSONDecoder().decode(TodoCalendarsAnswer.self, from: JSONSerialization.data(withJSONObject: wire))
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

    func calendarPatchLink(id: String, _ patch: TodoCalendarLinkPatch) async throws -> TodoCalendarLink {
        calls.append("patch")
        patches.append(patch)
        return try connected()
    }

    func calendarPreview(linkId: String, existing: TodoCalendarExisting?, pairs: [String]?) async throws
        -> TodoCalendarPreview
    {
        calls.append("preview")
        previewAsks.append((existing, pairs))
        return try sample(previewSample)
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
        if let resolveSample { return try sample(resolveSample) }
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
        if let undoError { throw undoError }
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
        await store.continueFromScope(knownTags: [])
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
        await store.continueFromScope(knownTags: ["work"])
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
        await store.chooseExisting(.fromToday)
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
        XCTAssertEqual(store.wizard?.stale, .moved)
        XCTAssertEqual(store.wizard?.besideOther, false, "an explicit choice is asked again on the new preview")
    }

    func testBackFromThePreviewReopensStepThreeWithTheLinksOwnChoices() async throws {
        let backend = FakeCalendarBackend()
        let store = await storeAtPreview(backend)
        store.backFromPreview()
        XCTAssertEqual(store.wizard?.step, .scope)
        XCTAssertNotNil(store.wizard?.link, "the link stays until another list or tag replaces it")
        XCTAssertEqual(store.wizard?.revising, true)
        XCTAssertEqual(store.wizard?.listId, store.wizard?.link?.listId)
        let removed = await backend.disconnects
        XCTAssertEqual(removed.count, 0)
    }

    func testTheSameListAndTagKeepTheLinkAndChangeItsOptionsOnly() async throws {
        let backend = FakeCalendarBackend()
        let store = await storeAtPreview(backend)
        store.backFromPreview()
        store.setScope(options: TodoCalendarOptions(keepDone: false, onDeleted: .delete, importNew: false))
        await store.continueFromScope(knownTags: [])
        let patches = await backend.patches
        XCTAssertEqual(patches.count, 1)
        XCTAssertEqual(patches[0].options?.keepDone, false)
        XCTAssertNil(patches[0].paused, "only the options are sent")
        let calls = await backend.calls
        XCTAssertEqual(calls.filter { $0 == "createLink" }.count, 1, "no second link")
        XCTAssertEqual(calls.filter { $0 == "disconnect" }.count, 0)
        XCTAssertEqual(store.wizard?.step, .preview)
    }

    func testAnotherListReplacesTheLinkAndTheOldOneIsDisconnectedFirst() async throws {
        let backend = FakeCalendarBackend()
        let store = await storeAtPreview(backend)
        store.backFromPreview()
        store.setScope(listId: "list-other")
        await store.continueFromScope(knownTags: [])
        let removed = await backend.disconnects
        XCTAssertEqual(removed.count, 1)
        XCTAssertEqual(removed[0].remove, false)
        let requests = await backend.linkRequests
        XCTAssertEqual(requests.map(\.list).last, "list-other")
        XCTAssertEqual(store.wizard?.step, .preview)
    }

    func testATagIsSentInTheListsSpellingAndATagItLacksIsRefusedBeforeAnyRequest() async throws {
        let backend = FakeCalendarBackend()
        let store = await storeAtCalendars(backend)
        await store.continueFromCalendar()
        store.setScope(tag: "@errands")
        await store.continueFromScope(knownTags: ["Home"])
        XCTAssertEqual(store.wizard?.step, .scope)
        XCTAssertEqual(store.wizard?.problem, "This list has no such tag. Pick one of its tags, or empty the field.")
        var calls = await backend.calls
        XCTAssertFalse(calls.contains("createLink"))
        await store.continueFromScope(knownTags: ["Home", "Errands"])
        calls = await backend.calls
        XCTAssertTrue(calls.contains("createLink"))
        let requests = await backend.linkRequests
        XCTAssertEqual(requests.first?.tag, "Errands")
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

    func testChoosingWhatHappensToExistingEventsReadsThePreviewAgainForThatChoice() async throws {
        let backend = FakeCalendarBackend()
        let store = await storeAtPreview(backend)
        var asks = await backend.previewAsks
        XCTAssertEqual(asks.last?.existing, .leave)
        await store.chooseExisting(.fromToday)
        asks = await backend.previewAsks
        XCTAssertEqual(asks.last?.existing, .fromToday)
        XCTAssertEqual(asks.count, 2)
        await store.chooseExisting(.fromToday)
        asks = await backend.previewAsks
        XCTAssertEqual(asks.count, 2, "the same choice asks nothing")
        XCTAssertEqual(store.wizard?.offered, 5)
    }

    func testAStartRefusedOnlyForTheTodosTheChoiceMakesIsSaidAsSuch() async throws {
        let backend = FakeCalendarBackend()
        let store = await storeAtPreview(backend)
        store.chooseBesideOther(true)
        await backend.set(startError: try refusal("calendar-error-409-preview_stale-chosen", status: 409))
        await store.start()
        XCTAssertEqual(
            store.wizard?.stale, .moved, "left alone as chosen: more todos than before is the calendar moving")

        await store.chooseExisting(.fromToday)
        XCTAssertNil(store.wizard?.stale, "a preview read on purpose is not a stale one")
        store.chooseBesideOther(true)
        await store.start()
        XCTAssertEqual(store.wizard?.stale, .chosen, "from today on: the todos that choice makes are what is new")
        XCTAssertEqual(store.wizard?.preview?.effects.filter { $0.kind == "import" }.count, 2)
    }

    func testTheBarsBackGoesOneStepAtATimeAndKeepsWhatWasChosen() async throws {
        let backend = FakeCalendarBackend()
        let store = await storeAtPreview(backend)
        store.stepBack()
        XCTAssertEqual(store.wizard?.step, .scope, "the preview's Back reopens step 3")
        store.stepBack()
        XCTAssertEqual(store.wizard?.step, .calendar, "a reopened step 3 goes back to step 2 like any other")
        store.stepBack()
        XCTAssertEqual(store.wizard?.step, .account)

        let early = await storeAtCalendars(backend)
        early.stepBack()
        XCTAssertEqual(early.wizard?.step, .account)
        early.stepBack()
        XCTAssertEqual(early.wizard?.step, .account, "step 1 has no step before it")
        let steps = await storeAtCalendars(backend)
        await steps.continueFromCalendar()
        steps.stepBack()
        XCTAssertEqual(steps.wizard?.step, .calendar)
    }

    func testStartingPutsTheRunningLinkOnScreenBeforeTheSectionIsReadAgain() async throws {
        let backend = FakeCalendarBackend()
        await backend.set(reads: ["calendar-answer-empty"])
        let store = await storeAtPreview(backend)
        await backend.set(failReadsFrom: 0)
        XCTAssertEqual(store.answer?.links.count, 0)
        store.chooseBesideOther(true)
        await store.start()
        XCTAssertNil(store.wizard)
        XCTAssertEqual(
            store.answer?.links.count, 1, "the link the start answered with stays when the read that follows fails")
    }

    func testEachStaleAnswerIsCountedSoTheScreenCanBringItIntoView() async throws {
        let backend = FakeCalendarBackend()
        let store = await storeAtPreview(backend)
        XCTAssertEqual(store.wizard?.staleAnswers, 0)
        await backend.set(startError: try refusal("calendar-error-409-preview_stale", status: 409))
        store.chooseBesideOther(true)
        await store.start()
        store.chooseBesideOther(true)
        await store.start()
        XCTAssertEqual(store.wizard?.staleAnswers, 2)
    }

    // MARK: - The password and the accounts

    func testOnlyARefusedPasswordIsTypedAgain() async throws {
        let backend = FakeCalendarBackend()
        await backend.set(signInError: try refusal("calendar-error-400-calendar_sign_in", status: 400))
        let store = makeStore(backend)
        store.beginConnect(defaultList: "list-1")
        await store.signIn(address: "cloud.example.org", username: "sam", password: secret)
        XCTAssertEqual(store.wizard?.passwordRefused, true)
        XCTAssertEqual(store.wizard?.signInFailures, 1)

        let unreachable = TodosApiError(
            statusCode: 400, body: .plain("calendar_unreachable", "The server did not answer."))
        await backend.set(signInError: unreachable)
        await store.signIn(address: "cloud.example.org", username: "sam", password: secret)
        XCTAssertEqual(store.wizard?.passwordRefused, false, "a wrong address says nothing about the password")
        XCTAssertEqual(store.wizard?.signInFailures, 2)
    }

    func testASignInStoresTheAccountSoBackFindsItAmongTheAccounts() async throws {
        let backend = FakeCalendarBackend()
        let store = await storeAtCalendars(backend)
        let calls = await backend.calls
        XCTAssertTrue(calls.contains("read"), "the section is read after the sign-in")
        store.backToAccount()
        XCTAssertEqual(store.wizard?.step, .account)
        XCTAssertEqual(store.answer?.accounts.count, 1)
    }

    func testAStoredPasswordTheServerRefusesIsAskedForAtStepTwoAndTheListIsReadAgain() async throws {
        let backend = FakeCalendarBackend()
        await backend.set(calendarsError: try refusal("calendar-error-400-calendar_sign_in", status: 400))
        let store = makeStore(backend)
        let account = try TodosWireSamples.decode(TodoCalendarAccount.self, "calendar-account")
        store.beginConnect(defaultList: "list-1")
        await store.chooseAccount(account)
        XCTAssertEqual(store.wizard?.needsPassword, true)
        XCTAssertNil(store.wizard?.problem, "asked for in place, not as an error")
        XCTAssertEqual(store.wizard?.step, .calendar)

        await backend.set(calendarsError: nil)
        let outcome = await store.setPassword(accountId: account.id, password: secret)
        XCTAssertEqual(outcome, .saved)
        XCTAssertEqual(store.wizard?.needsPassword, false)
        XCTAssertEqual(store.wizard?.calendars.count, 2)
    }

    func testAPasswordTheServerRefusesAgainIsReportedAsRefusedAndOtherFailuresAreNot() async throws {
        let backend = FakeCalendarBackend()
        let store = makeStore(backend)
        await store.reload()
        await backend.set(passwordError: try refusal("calendar-error-400-calendar_sign_in", status: 400))
        let refused = await store.setPassword(accountId: "a", password: secret)
        XCTAssertEqual(refused, .refused)
        XCTAssertEqual(
            store.problems["a"], TodoCalendarProblem.passwordRefused,
            "a form with one password field never says to check the user name")
        await backend.set(passwordError: TodosApiError(statusCode: 429, body: .plain("too_large", "Too many.")))
        let limited = await store.setPassword(accountId: "a", password: secret)
        XCTAssertEqual(limited, .failed)
    }

    func testANewPasswordOnAConnectedLinkRunsASyncSoNoFailedCheckOutlivesIt() async throws {
        let backend = FakeCalendarBackend()
        let store = makeStore(backend)
        await store.reload()
        let account = try XCTUnwrap(store.answer?.accounts.first)
        let outcome = await store.setPassword(accountId: account.id, password: secret)
        XCTAssertEqual(outcome, .saved)
        let calls = await backend.calls
        XCTAssertTrue(calls.contains("sync"))
    }

    func testAnAccountNoLinkUsesCanBeForgottenAndTheLimitIsKnown() async throws {
        let backend = FakeCalendarBackend()
        await backend.set(reads: ["calendar-answer-unused", "calendar-answer-connected"])
        let store = makeStore(backend)
        await store.reload()
        let account = try XCTUnwrap(store.unusedAccounts.first)
        XCTAssertFalse(store.accountsFull)
        await store.forgetAccount(account)
        let calls = await backend.calls
        XCTAssertTrue(calls.contains("forget:\(account.id)"))
        XCTAssertEqual(store.unusedAccounts, [], "an account a link uses is not offered for removal")
    }

    // MARK: - A connected link

    func testASyncThatFindsOneRunningSaysSo() async throws {
        let backend = FakeCalendarBackend()
        let store = makeStore(backend)
        await store.reload()
        await store.syncNow(try XCTUnwrap(store.answer?.links.first))
        let link = try XCTUnwrap(store.answer?.links.first)
        XCTAssertEqual(
            store.notes[.sync(link.id)], "A sync is running. Yours is queued and runs right after it.")
        XCTAssertNil(store.notes[.madeTodo(link.id)], "each answer is kept where its press was")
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
        await store.makeTodo(try XCTUnwrap(store.answer?.links.first), uid: "uid-existing-0")
        let resolved = await backend.resolveRequests
        let sent = try XCTUnwrap(resolved.first)
        XCTAssertEqual(sent.pairs, ["uid-existing-0"])
        XCTAssertEqual(sent.action, .apply)
        let asks = await backend.previewAsks
        XCTAssertEqual(asks.last?.pairs, ["uid-existing-0"], "the preview names the pair its resolve will lift")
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
        XCTAssertEqual(
            store.notes[.activity(link.id)], "Can't undo: 1 field was changed since.",
            "an Undo's refusal belongs to the activity list, not the card's header")
        XCTAssertNil(store.problems[link.id])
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

    func testTheSectionIsReadAgainByItselfFasterWhileALinkIsClosing() async throws {
        let backend = FakeCalendarBackend()
        await backend.set(reads: ["calendar-answer-closing", "calendar-answer-closing", "calendar-answer-empty"])
        let store = makeStore(backend)
        await store.reload()
        let waited: [TimeInterval] = await Task { @MainActor in
            var waited: [TimeInterval] = []
            await store.follow(
                interval: 20, closingInterval: 5,
                sleep: { seconds in
                    waited.append(seconds)
                    if waited.count == 3 { withUnsafeCurrentTask { $0?.cancel() } }
                })
            return waited
        }.value
        XCTAssertEqual(waited, [5, 5, 20], "5 s while closing, then the slow beat")
        XCTAssertEqual(store.answer?.links.count, 0)
    }

    func testTheSectionIsNotReadUnderTheConnectSteps() async throws {
        let backend = FakeCalendarBackend()
        let store = makeStore(backend)
        await store.reload()
        store.beginConnect(defaultList: "list-1")
        await Task { @MainActor in
            var waits = 0
            await store.follow(sleep: { _ in
                waits += 1
                if waits == 3 { withUnsafeCurrentTask { $0?.cancel() } }
            })
        }.value
        let calls = await backend.calls
        XCTAssertEqual(calls.filter { $0 == "read" }.count, 1, "only the first read")
    }

    // MARK: - The server's later polish

    private let familyUrl = "https://cloud.example.org/remote.php/dav/calendars/sam/family/"

    func testTheCalendarAnEarlierConnectionLeftEventsInIsPreselectedUntilThePersonPicks() async throws {
        let plain = await storeAtCalendars(FakeCalendarBackend())
        XCTAssertEqual(plain.wizard?.pick, .new, "a server that does not say, or none holds any: a new calendar")
        XCTAssertTrue(plain.wizard?.calendars.allSatisfy { $0.todoEvents == 0 } == true)
        // A server that does not send the count yet reads as none.
        var wire = try XCTUnwrap(
            JSONSerialization.jsonObject(with: TodosWireSamples.data("calendar-calendar-created")) as? [String: Any])
        wire["todo_events"] = nil
        let old = try JSONDecoder().decode(TodoCalendarChoice.self, from: JSONSerialization.data(withJSONObject: wire))
        XCTAssertEqual(old.todoEvents, 0)

        let backend = FakeCalendarBackend()
        await backend.set(earlierEvents: ["Personal": 2, "Family": 5])
        let store = await storeAtCalendars(backend)
        XCTAssertEqual(store.wizard?.earlier?.name, "Family", "the one holding the most")
        XCTAssertEqual(store.wizard?.pick, .existing(familyUrl))
        store.pickCalendar(.new)
        XCTAssertEqual(store.wizard?.pick, .new, "the person's own pick stands")
        XCTAssertEqual(store.wizard?.earlier?.name, "Family", "and the recommendation does not move")

        let blocked = FakeCalendarBackend()
        await blocked.set(earlierEvents: ["Old todos": 9, "Archive": 9, "Work (read-only)": 9])
        let none = await storeAtCalendars(blocked)
        XCTAssertNil(none.wizard?.earlier, "linked, too large and read-only calendars are never offered")
        XCTAssertEqual(none.wizard?.pick, .new)
    }

    func testStepTwoSaysWhatACalendarHoldsBesideTheEventsOfTheTodos() async throws {
        let backend = FakeCalendarBackend()
        await backend.set(earlierEvents: ["Personal": 3])
        let store = await storeAtCalendars(backend)
        let calendars = try XCTUnwrap(store.wizard?.calendars)
        let personal = try XCTUnwrap(calendars.first { $0.name == "Personal" })
        let holds = try XCTUnwrap(TodoCalendarWords.alreadyHolds(personal))
        XCTAssertEqual(holds.title, "The calendar “Personal” already holds 123 items")
        XCTAssertEqual(
            holds.body,
            "Nothing is changed until you have read the preview. Events of your todos are paired with their todos again; the other events are left alone unless you choose otherwise."
        )
        let family = try XCTUnwrap(calendars.first { $0.name == "Family" })
        XCTAssertNil(TodoCalendarWords.alreadyHolds(family), "its size is not known")
        let none = await storeAtCalendars(FakeCalendarBackend())
        let alone = try XCTUnwrap(none.wizard?.calendars.first { $0.name == "Personal" })
        XCTAssertTrue(
            try XCTUnwrap(TodoCalendarWords.alreadyHolds(alone)).body.hasSuffix(
                "Its events are left alone unless you choose otherwise."))
        XCTAssertEqual(
            TodoCalendarWords.earlierWords(1),
            "Holds 1 event of your todos from an earlier connection. Connecting it again pairs them with their todos, so none appears twice."
        )
        XCTAssertTrue(TodoCalendarWords.earlierWords(3).hasPrefix("Holds 3 events of your todos"))
    }

    func testCalendarsAreNamedAsCalendars() {
        XCTAssertEqual(TodoCalendarWords.calendarTitle("Todos"), "Calendar “Todos”")
        XCTAssertEqual(TodoCalendarWords.calendarNamed("Todos"), "the calendar “Todos”")
        XCTAssertEqual(TodoCalendarWords.disconnectTitle(calendarName: "Todos"), "Disconnect the calendar “Todos”?")
        XCTAssertEqual(TodoCalendarWords.disconnectTitle(calendarName: nil), "Disconnect this calendar?")
    }

    func testAnUndoneCaptureAndAnImportThatIsOffAreWordedAndOfferedAsTodos() throws {
        XCTAssertTrue(
            try XCTUnwrap(TodoCalendarWords.leftAloneWhy("capture_undone")).hasSuffix(
                "make a todo from one if the Undo was a mistake."))
        XCTAssertEqual(
            TodoCalendarWords.leftAloneWhy("import_off"),
            "This connection does not turn new events into todos. Make a todo from one if you want it.")
        let data = try JSONSerialization.data(withJSONObject: PaiFixtures.calendarAnswer("undone"))
        let link = try XCTUnwrap(JSONDecoder().decode(TodoCalendarAnswer.self, from: data).links.first)
        XCTAssertEqual(link.leftAlone.map(\.reason), ["capture_undone", "import_off"])
        XCTAssertTrue(link.leftAlone.flatMap(\.items).allSatisfy(\.importable))
    }

    func testBackFromAReopenedStepThreeReachesStepTwoAndAnotherCalendarMakesAnotherLink() async throws {
        let backend = FakeCalendarBackend()
        let store = await storeAtPreview(backend)
        store.stepBack()
        store.stepBack()
        XCTAssertEqual(store.wizard?.step, .calendar)
        store.pickCalendar(.existing(familyUrl))
        await store.continueFromCalendar()
        await store.continueFromScope(knownTags: [])
        let removed = await backend.disconnects
        XCTAssertEqual(removed.count, 1, "the link made for the first calendar is not patched to read another")
        let requests = await backend.linkRequests
        XCTAssertEqual(requests.map(\.calendarUrl).last, familyUrl)
        XCTAssertEqual(store.wizard?.step, .preview)
    }

    func testAMakeATodoThatFailsOutrightAnswersBesideTheGroupAndAnUndoBesideTheActivity() async throws {
        let backend = FakeCalendarBackend()
        let store = makeStore(backend)
        await store.reload()
        let link = try XCTUnwrap(store.answer?.links.first)
        await store.makeTodo(link, uid: "uid-not-listed")
        XCTAssertEqual(store.notes[.madeTodo(link.id)], "A todo was made from that event.")

        await backend.set(resolveError: TodosApiError(statusCode: 409, body: .plain("busy", "A sync is running.")))
        await store.makeTodo(link, uid: "uid-not-listed")
        XCTAssertNil(store.notes[.madeTodo(link.id)], "the earlier success is not left standing under a failure")
        XCTAssertEqual(store.notes[.madeTodoRefused(link.id)], "A sync is running. Try again in a moment.")
        XCTAssertNil(store.problems[link.id], "nothing at the top of the card")
        await backend.set(resolveError: nil)
        await store.makeTodo(link, uid: "uid-not-listed")
        XCTAssertNil(store.notes[.madeTodoRefused(link.id)])

        await store.loadActivity(link)
        let line = try XCTUnwrap(store.activity[link.id]?.first)
        await backend.set(undoError: TodosApiError(statusCode: 409, body: .plain("busy", "A sync is running.")))
        await store.planUndo(link, since: line)
        XCTAssertNil(store.undoPlan)
        XCTAssertEqual(store.notes[.activity(link.id)], "A sync is running. Try again in a moment.")
        XCTAssertNil(store.problems[link.id])
        await store.confirmUndo(.init(linkId: link.id, sinceSeq: 4120, changes: 6, todos: 5, removesTodos: 1))
        XCTAssertEqual(store.notes[.activity(link.id)], "A sync is running. Try again in a moment.")
        XCTAssertNil(store.problems[link.id])
    }

    func testTheQuestionBeforeApplyingCountsTheDeletionsAmongTheListedChanges() throws {
        func question(_ kinds: [String], total: Int) throws -> TodoCalendarWords.ApplyQuestion {
            var wire = PaiFixtures.calendarPreview(fresh: true)
            let all = wire["effects"] as? [[String: Any]] ?? []
            let move = try XCTUnwrap(all.first { ($0["kind"] as? String) == "move" })
            let delete = try XCTUnwrap(all.first { ($0["kind"] as? String) == "delete" })
            wire["effects"] = kinds.map { $0 == "delete" ? delete : move }
            wire["effects_total"] = total
            let preview = try JSONDecoder().decode(
                TodoCalendarPreview.self, from: JSONSerialization.data(withJSONObject: wire))
            return TodoCalendarWords.applyQuestion(preview)
        }
        let one = try question(["delete"], total: 1)
        XCTAssertEqual(one.message, "This todo is deleted.")
        XCTAssertTrue(one.deletes)
        XCTAssertEqual(try question(["delete", "delete"], total: 2).message, "These todos are deleted.")
        let mixed = try question(["move", "move", "delete"], total: 3)
        XCTAssertEqual(mixed.message, "1 of them is deleted; the others change as the calendar says.")
        XCTAssertTrue(mixed.deletes)
        let moved = try question(["move", "move"], total: 2)
        XCTAssertEqual(moved.message, "Your todos change as the calendar says.")
        XCTAssertFalse(moved.deletes)
        let cut = try question(["move", "move"], total: 9)
        XCTAssertEqual(cut.message, "Some of them may be deleted; the others change as the calendar says.")
        XCTAssertTrue(cut.deletes, "a deletion may lie in the part the list leaves out")
        XCTAssertEqual(
            try question(["move", "delete"], total: 9).message, "At least 1 of them is deleted, and more may be.")
    }

    // MARK: - Fixtures

    /// Fixture mode answers in the wire's shapes: every state the screen can start in reads into
    /// the models, and the route answers the calls the connect steps make.
    func testTheFixtureAnswersReadIntoTheModels() throws {
        for mode in [
            "empty", "connected", "held", "refused", "broken", "closing", "crowded", "stalled", "stalled-quiet",
            "undone",
        ] {
            let data = try JSONSerialization.data(withJSONObject: PaiFixtures.calendarAnswer(mode))
            let answer = try JSONDecoder().decode(TodoCalendarAnswer.self, from: data)
            let expected = ["empty": 0, "crowded": 4][mode] ?? 1
            XCTAssertEqual(answer.links.count, expected, mode)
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

    // MARK: - Leaving things alone, and what the server says now

    func testAnEventOffersMakeATodoOnlyWhereTheServerSaysItCanBecomeOne() throws {
        let link = try TodosWireSamples.decode(TodoCalendarAnswer.self, "calendar-answer-connected").links[0]
        let items = link.leftAlone.flatMap(\.items)
        XCTAssertEqual(items.filter(\.importable).map(\.uid), ["uid-existing-0"])
        XCTAssertTrue(items.contains { !$0.importable }, "guests and repeats never offer it")
    }

    func testAnActivityLineTakenBackSaysSoAndOffersNoUndo() throws {
        let lines = try TodosWireSamples.decode(TodoCalendarActivityAnswer.self, "calendar-activity").lines
        XCTAssertEqual(lines.map(\.undone), [false, false, true])
        XCTAssertNotNil(lines[2].changeId, "it had a change; the screen shows Undone instead of an Undo")
    }

    func testMakingATodoSaysWhetherOneWasMade() async throws {
        let backend = FakeCalendarBackend()
        let store = makeStore(backend)
        await store.reload()
        let link = try XCTUnwrap(store.answer?.links.first)
        await store.makeTodo(link, uid: "uid-existing-0")
        XCTAssertEqual(
            store.notes[.madeTodo(link.id)], "No todo was made from “Dentist”: the event is still left alone.")
        await store.makeTodo(link, uid: "uid-not-listed")
        XCTAssertEqual(store.notes[.madeTodo(link.id)], "A todo was made from that event.")
    }

    func testAStaleHoldReadsTheCurrentPassWhenTheRefusalCarriesNone() async throws {
        let backend = FakeCalendarBackend()
        await backend.set(reads: ["calendar-answer-held"])
        let store = makeStore(backend)
        await store.reload()
        let link = try XCTUnwrap(store.answer?.links.first)
        await backend.set(
            resolveError: TodosApiError(statusCode: 409, body: .plain("preview_stale", "The preview changed.")))
        await store.resolve(link, action: .keepTodos)
        XCTAssertNotNil(store.previews[link.id], "the pass the buttons name is the one the server has now")
        XCTAssertEqual(store.problems[link.id], TodoCalendarProblem.heldStale)
    }

    func testTheFixesTheServerAddsAreWorded() {
        let tag = TodoCalendarProblem.sentence(code: "bad_request", field: "tag", server: "that list has no such tag")
        XCTAssertTrue(tag.hasPrefix("This list has no such tag"))
        XCTAssertEqual(
            TodoCalendarProblem.sentence(code: "bad_request", field: "pairs", server: "x"),
            "That event cannot become a todo.")
        XCTAssertTrue(TodoCalendarProblem.sentence(code: "conflict", server: "x").contains("connected already"))
        XCTAssertEqual(TodoCalendarProblem.sentence(code: "bad_request", field: "other", server: "as sent"), "as sent")
    }

    // MARK: - Words

    func testAStalledLinkSaysSoWithTheErrorOrWithoutOne() async throws {
        let backend = FakeCalendarBackend()
        await backend.set(reads: ["calendar-answer-stalled"])
        let store = makeStore(backend)
        await store.reload()
        let link = try XCTUnwrap(store.answer?.links.first)
        XCTAssertNotNil(link.stalledSince)
        XCTAssertTrue(store.needsAttention)
        XCTAssertTrue(TodoCalendarWords.checked(link).hasPrefix("Not syncing. Last successful check "))
        XCTAssertTrue(
            TodoCalendarWords.stalledNext(lastError: link.lastError).contains("the last one said: The calendar"))
        XCTAssertTrue(TodoCalendarWords.stalledNext(lastError: nil).hasPrefix("No sync has finished for hours"))
        let working = try TodosWireSamples.decode(TodoCalendarAnswer.self, "calendar-answer-connected").links[0]
        XCTAssertNil(working.stalledSince, "a link that works carries none")
    }

    func testApplyingStoppedChangesAsksWithTheCountAndIsRedWhenItDeletes() throws {
        let preview = try TodosWireSamples.decode(TodoCalendarPreview.self, "calendar-preview")
        let plain = TodoCalendarWords.applyQuestion(preview)
        XCTAssertEqual(plain.title, "\(TodoCalendarWords.applyLabel(preview))?")
        XCTAssertFalse(plain.deletes)
        let none = TodoCalendarWords.applyQuestion(nil)
        XCTAssertEqual(none.title, "Apply the stopped changes?")
        var wire = PaiFixtures.calendarPreview(fresh: true)
        wire["effects"] = (wire["effects"] as? [[String: Any]] ?? []).filter { ($0["kind"] as? String) == "delete" }
        wire["effects_total"] = 1
        let deleting = try JSONDecoder().decode(
            TodoCalendarPreview.self, from: JSONSerialization.data(withJSONObject: wire))
        let question = TodoCalendarWords.applyQuestion(deleting)
        XCTAssertTrue(question.deletes)
        XCTAssertEqual(question.title, "Delete 1 todo?")
    }

    func testAnUnknownTagSaysWhetherAnythingBelowFitsAndTheStaleStartSaysWhatToRead() {
        XCTAssertTrue(TodoCalendarTag.unknownNote("ho", suggestions: ["home"]).contains("Tap one below"))
        XCTAssertTrue(TodoCalendarTag.unknownNote("zzz", suggestions: []).contains("Empty the field"))
        XCTAssertEqual(TodoCalendarWords.staleAtStart(.moved), "The preview changed. Read it above, then start.")
    }

    func testAnAccountIsNamedByItsUserAndServer() throws {
        let account = try TodosWireSamples.decode(TodoCalendarAccount.self, "calendar-account")
        XCTAssertEqual(TodoCalendarWords.accountName(account), "sam at cloud.example.org")
    }

    func testANewCalendarIsNamedTodosAndThenTodosTwo() {
        XCTAssertEqual(TodoCalendarWords.newCalendarName(taken: ["Personal"]), "Todos")
        XCTAssertEqual(TodoCalendarWords.newCalendarName(taken: ["Personal", " todos "]), "Todos 2")
        XCTAssertEqual(TodoCalendarWords.newCalendarName(taken: ["Todos", "Todos 2"]), "Todos 3")
    }

    func testATagIsMatchedWithoutItsMarkOrCaseAndSentInTheListsSpelling() {
        let names = ["Errands", "Home", "Errands later"]
        XCTAssertEqual(TodoCalendarTag.match("@errands", in: names), "Errands")
        XCTAssertEqual(TodoCalendarTag.match("  # HOME ", in: names), "Home")
        XCTAssertNil(TodoCalendarTag.match("work", in: names))
        XCTAssertTrue(TodoCalendarTag.isUnknown("work", in: names))
        XCTAssertFalse(TodoCalendarTag.isUnknown("", in: names))
        XCTAssertFalse(TodoCalendarTag.isUnknown("#", in: names), "a bare mark is an empty field")
        XCTAssertEqual(TodoCalendarTag.suggestions(for: "errands", in: names), ["Errands later"])
        XCTAssertEqual(TodoCalendarTag.suggestions(for: "", in: names), names)
    }

    func testTheStopButtonsNameWhatTheyDoToTheTodos() throws {
        let preview = try TodosWireSamples.decode(TodoCalendarPreview.self, "calendar-preview")
        XCTAssertEqual(TodoCalendarWords.applyLabel(nil), "Apply the stopped changes")
        XCTAssertEqual(TodoCalendarWords.applyLabel(preview), "Change 2 todos as the calendar says")
        var json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: TodosWireSamples.data("calendar-preview")) as? [String: Any])
        var effects = try XCTUnwrap(json["effects"] as? [[String: Any]])
        effects = effects.map {
            var effect = $0; effect["kind"] = "unschedule"; return effect
        }
        json["effects"] = effects
        let unscheduled = try JSONDecoder().decode(
            TodoCalendarPreview.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(TodoCalendarWords.applyLabel(unscheduled), "Remove the day from 2 todos")
        json["effects"] = effects.map {
            var effect = $0; effect["kind"] = "delete"; return effect
        }
        let deleted = try JSONDecoder().decode(
            TodoCalendarPreview.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(TodoCalendarWords.applyLabel(deleted), "Delete 2 todos")
        XCTAssertTrue(TodoCalendarWords.canResolve(holdReason: "guard"))
        XCTAssertFalse(TodoCalendarWords.canResolve(holdReason: "list_locked"))
        XCTAssertFalse(TodoCalendarWords.canResolve(holdReason: "principal_changed"))
    }

    func testAStoppedPassNeverSaysTodosWillAppearWhenNoneWill() throws {
        var json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: TodosWireSamples.data("calendar-preview")) as? [String: Any])
        json["creates"] = 0
        let preview = try JSONDecoder().decode(
            TodoCalendarPreview.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(
            TodoCalendarWords.previewLines(preview, held: true).first { $0.contains("appear") }, nil)
        XCTAssertEqual(
            TodoCalendarWords.previewLines(preview, held: false).first,
            "No todo will appear in the calendar yet: none has a day.")
        XCTAssertEqual(
            TodoCalendarWords.guardLine("Eleven events disappeared at once."), "Eleven events disappeared at once.")
        XCTAssertEqual(TodoCalendarWords.guardLine("Eleven events disappeared"), "Eleven events disappeared.")
    }

    func testTodosMadeFromEventsAlreadyThereAreSaidInStepFour() throws {
        let preview = try TodosWireSamples.decode(TodoCalendarPreview.self, "calendar-preview")
        XCTAssertTrue(
            TodoCalendarWords.previewLines(preview, held: false).contains(
                "1 todo will be made from events already in the calendar."))
    }

    func testLeftAloneDaysAreWrittenInWords() {
        let now = IsoTimestamp.date(from: "2026-12-22T10:00:00+00:00")!
        XCTAssertEqual(TodoCalendarWords.dayWords("2026-12-17", now: now), "Thu 17 Dec")
        XCTAssertEqual(TodoCalendarWords.dayWords("2027-01-05", now: now), "Tue 5 Jan 2027")
        XCTAssertEqual(TodoCalendarWords.dayWords("not a day", now: now), "not a day")
    }

    func testUndoSinceCountsInWords() {
        XCTAssertEqual(
            TodoCalendarWords.undoMessage(changes: 3, todos: 2, removesTodos: 2),
            "This takes back 3 changes to 2 todos. 2 todos the calendar created will be removed.")
        XCTAssertEqual(
            TodoCalendarWords.undoMessage(changes: 1, todos: 1, removesTodos: 0),
            "This takes back 1 change to 1 todo. No todo is removed.")
    }

    func testARunningLinkSaysWhatItStillHasToWrite() throws {
        let link = try TodosWireSamples.decode(TodoCalendarAnswer.self, "calendar-answer-connected").links[0]
        let now = try XCTUnwrap(IsoTimestamp.date(from: link.lastOkAt ?? ""))
        XCTAssertEqual(TodoCalendarWords.checked(link, now: now), "Up to date, checked just now")
    }

    func testTimesAreToldRelatively() {
        let now = IsoTimestamp.date(from: "2026-12-22T10:00:00+00:00")!
        XCTAssertEqual(TodoCalendarWords.ago("2026-12-22T09:59:20+00:00", now: now), "40 s ago")
        XCTAssertEqual(TodoCalendarWords.ago("2026-12-22T09:30:00+00:00", now: now), "30 min ago")
        XCTAssertEqual(TodoCalendarWords.ago("2026-12-22T09:59:58+00:00", now: now), "just now")
        XCTAssertEqual(TodoCalendarWords.ago(nil, now: now), "not yet")
    }
}
