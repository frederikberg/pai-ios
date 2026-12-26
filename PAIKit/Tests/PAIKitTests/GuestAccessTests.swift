import XCTest

@testable import PAIKit

private actor GuestSender: OutboxSending, FeedbackSending {
    private let error: PaiError
    private(set) var attempts = 0

    init(refusing error: PaiError) { self.error = error }

    func postMessage(
        sessionId: String?, message: String, clientMessageId: String, files: [PaiFileUpload],
        draftAttachmentIds: [String], supersededUploadIds: [String], sessionType: String?, workingDir: String?,
        agent: String?, model: String?, thinking: String?, clientMode: String?, heldTake: HeldTake?, noMemory: Bool?,
        draftVersion: Int?, seenMessageId: Int?, fromReport: String?, namespace: String?
    ) async throws -> PostMessageResponse {
        attempts += 1
        throw error
    }

    func postFeedback(
        sessionId: String, text: String, clientMessageId: String, files: [PaiFileUpload], namespace: String?
    ) async throws -> FeedbackResponse {
        attempts += 1
        throw error
    }
}

/// What a guest is offered, on the screens that start something.
@MainActor
final class GuestAccessTests: XCTestCase {
    private func type(_ id: String, shared: Bool? = nil) -> SessionType {
        SessionType(id: id, name: id, icon: "💬", shared: shared)
    }

    private func guest(ultrafast: Bool) -> Capabilities {
        Capabilities(
            role: .guest, offeredTypes: [type("ns-anna")] + (ultrafast ? [type("ultrafast")] : []))
    }

    /// Whatever a guest's arrangement holds, no tile may start a type the server refuses them, and
    /// the switch in the owner's settings removes ultra-fast everywhere.
    func testAGuestStartsOnlyWhatTheServerOffers() {
        for offersUltrafast in [true, false] {
            let capabilities = guest(ultrafast: offersUltrafast)
            let offered = Set((capabilities.offeredTypes ?? []).map(\.id))
            for action in QuickAction.allCases where action.isAvailable(to: capabilities) {
                if action.isSessionAction {
                    let type = action == .newChat ? capabilities.ownChatType : action.sessionType
                    XCTAssertTrue(offered.contains(type ?? ""), "\(action) starts \(type ?? "nothing")")
                }
            }
            XCTAssertEqual(QuickAction.ultrafast.isAvailable(to: capabilities), offersUltrafast)
            XCTAssertTrue(QuickAction.newChat.isAvailable(to: capabilities))
        }
    }

    func testTheOwnerKeepsTheirSessionTilesAndGetsNoChatTile() {
        for role in [UserRole.owner, nil] {
            let capabilities = Capabilities(role: role)
            XCTAssertTrue(QuickAction.home.isAvailable(to: capabilities))
            XCTAssertTrue(QuickAction.ultrafast.isAvailable(to: capabilities))
            XCTAssertFalse(QuickAction.newChat.isAvailable(to: capabilities))
        }
    }

    /// The library lists only what the person can use, so a drag is told in those rows' positions;
    /// the rows left out must keep their places.
    func testReorderingTheShownRowsLeavesTheOthersInPlace() {
        let store = QuickActionsStore(storage: nil)
        let before = store.grid
        let visible = before.filter { $0 != .action(.computer) }
        store.move(in: .grid, showing: visible, fromOffsets: IndexSet(integer: 0), toOffset: 3)

        XCTAssertEqual(store.grid.firstIndex(of: .action(.computer)), before.firstIndex(of: .action(.computer)))
        XCTAssertNotEqual(store.grid, before)
        XCTAssertEqual(Set(store.grid), Set(before))
    }

    func testARoleChangesOnlyAnArrangementNobodyTouched() {
        let untouched = QuickActionsStore(storage: nil)
        untouched.adopt(guest: true)
        XCTAssertEqual(untouched.arrangement, .guestStandard)

        let arranged = QuickActionsStore(storage: nil)
        arranged.place(.action(.weather), in: .hidden)
        let mine = arranged.arrangement
        arranged.adopt(guest: true)
        XCTAssertEqual(arranged.arrangement, mine)
    }

    // MARK: - The new-session screen

    private func makeCreateStore() async -> CreateSessionStore {
        let machineApi = FakeMachineDirectoryApi()
        let types = [type("ns-anna"), type("ultrafast")]
        await machineApi.setResult(
            .success([
                Machine(
                    slug: "vm", displayName: "PAI", online: true, lastSeenAt: nil, ingestEnabled: true,
                    capabilities: .init(fastSessions: false, reboot: false, shell: false, rcLocal: true),
                    sessionTypes: types)
            ]))
        let machines = MachineStore(api: machineApi)
        await machines.refresh()
        let store = CreateSessionStore(machines: machines, api: FakeCreateSessionApi())
        store.isGuest = true
        await store.start()
        return store
    }

    func testAGuestsFolderPickKeepsTheirNamespaceType() async {
        let store = await makeCreateStore()
        store.selectWorkingDir("/srv/anna/garden")

        XCTAssertEqual(store.selectedSessionTypeId, "ns-anna")
        XCTAssertEqual(store.workingDir, "/srv/anna/garden")
    }

    func testAChosenTypeAGuestIsNotOfferedGivesWayToTheirChat() async {
        let store = await makeCreateStore()
        store.selectSessionType("fast")
        store.dropUnofferedType()

        XCTAssertEqual(store.selectedSessionTypeId, "ns-anna")
    }

    func testAChatIsNeverFiledInASharedSpaceUnasked() {
        let shared = GuestSpace(slug: "familie", name: "Familie", shared: true)
        let other = GuestSpace(slug: "garden", name: "Garden", shared: true)
        let own = GuestSpace(slug: "anna", name: "Anna", shared: false)

        XCTAssertNil(GuestSpace.resolve(chosen: nil, among: [shared, other]))
        XCTAssertEqual(GuestSpace.resolve(chosen: nil, among: [shared, own]), own)
        XCTAssertEqual(GuestSpace.resolve(chosen: "familie", among: [shared, own]), shared)
    }

    // MARK: - Sending

    private func drain(_ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(5)
        while !condition(), Date() < deadline { try? await Task.sleep(for: .milliseconds(10)) }
    }

    func testARefusedGuestMessageGoesBackToTheComposer() async {
        let sender = GuestSender(refusing: .detail("Ultra-fast is paused.", statusCode: 409))
        let outbox = OutboxStore(api: sender, storage: OutboxInMemoryStorage())
        var returned: [String] = []
        outbox.onRefused = { entry, _ in returned.append(entry.text) }
        var sentence: String?
        outbox.onRefusalReturned = { _, message in sentence = message }

        outbox.enqueue(
            OutboxEntry(target: .session(sessionId: "s1"), text: "what is for dinner", returnsTextOnRefusal: true))
        await drain { sentence != nil }

        XCTAssertEqual(returned, ["what is for dinner"])
        XCTAssertEqual(sentence, "Ultra-fast is paused.")
        XCTAssertTrue(outbox.entries.isEmpty)
    }

    func testAGuestsMistralChatIsOneWhoseRefusedSendReturnsToTheComposer() {
        let mistral = SessionFixture.make(model: "vibe:large")
        let claude = SessionFixture.make(model: "opus")
        XCTAssertTrue(SessionModelSwitch.isGuestMistralChat(mistral, live: nil, isGuest: true))
        XCTAssertFalse(SessionModelSwitch.isGuestMistralChat(mistral, live: nil, isGuest: false))
        XCTAssertFalse(SessionModelSwitch.isGuestMistralChat(claude, live: nil, isGuest: true))
        XCTAssertFalse(SessionModelSwitch.isGuestMistralChat(nil, live: nil, isGuest: true))
    }

    func testAGuestsRefusedMistralSendReturnsItsTextAndOtherRefusalsKeepTheirRules() async {
        let used = PaiError.detail("The guests' Mistral share for this week is used up.", statusCode: 409)
        let outbox = OutboxStore(api: GuestSender(refusing: used), storage: OutboxInMemoryStorage())
        var returned: [String] = []
        outbox.onRefused = { entry, _ in returned.append(entry.text) }
        outbox.enqueue(OutboxEntry(target: .session(sessionId: "s1"), text: "hello", returnsTextOnRefusal: true))
        await drain { !returned.isEmpty }
        XCTAssertEqual(returned, ["hello"])
        XCTAssertTrue(outbox.entries.isEmpty)

        // An entry that does not ask for it (an owner's, a Claude chat) stays as a failed message.
        let plain = OutboxStore(api: GuestSender(refusing: used), storage: OutboxInMemoryStorage())
        plain.enqueue(OutboxEntry(target: .session(sessionId: "s2"), text: "kept"))
        await drain { plain.entries.first?.state == .failed }
        XCTAssertEqual(plain.entries.first?.state, .failed)
        XCTAssertEqual(plain.entries.first?.text, "kept")
    }

    /// A server that does not yet take a report without a session must not lose it.
    func testAReportTheServerCannotTakeYetIsKept() async {
        let sender = GuestSender(
            refusing: .detail("'text' and 'session_id' are text fields", statusCode: 400))
        let outbox = OutboxStore(api: sender, storage: OutboxInMemoryStorage())
        outbox.enqueue(OutboxEntry(target: .feedback(sessionId: ""), text: "the photo button did nothing"))
        await drain { outbox.entries.first.map { $0.attempts > 0 } ?? false }

        XCTAssertNotEqual(outbox.entries.first?.state, .failed)
        XCTAssertEqual(outbox.entries.first?.text, "the photo button did nothing")
    }
}
