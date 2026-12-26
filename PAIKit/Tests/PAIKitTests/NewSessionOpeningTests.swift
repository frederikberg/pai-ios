import Foundation
import XCTest

@testable import PAIKit

/// What an opening of the new-session screen starts on: the default kind, unless a message is being
/// written or a tile asked for a kind.
@MainActor
final class NewSessionOpeningTests: XCTestCase {

    private let drafts = DraftStore(api: ListingDraftsApi())
    private var machines: MachineStore!

    private func prepare() async {
        let api = FakeMachineDirectoryApi()
        let types = ["home", "ultrafast", "research"].map { SessionType(id: $0, name: $0, icon: "") }
        await api.setResult(
            .success([
                Machine(
                    slug: "vm", displayName: "vm", online: true, lastSeenAt: nil, ingestEnabled: true,
                    capabilities: .init(fastSessions: true, reboot: true, shell: true, rcLocal: true),
                    sessionTypes: types)
            ]))
        machines = MachineStore(api: api)
        await machines.refresh()
    }

    private func open(asked: String? = nil) async -> CreateSessionStore {
        let screen = CreateSessionStore(machines: machines, api: FakeCreateSessionApi())
        await screen.start()
        screen.open(drafts: drafts, asked: asked, holdsMore: false)
        return screen
    }

    private func choose(_ type: String, on screen: CreateSessionStore) {
        screen.selectSessionType(type)
        drafts.selectSessionType(type)
    }

    private var draft: DraftEntry { drafts.draft(for: DraftKey.newSession) }

    func testASendLeavesNoChoiceBehind() async {
        await prepare()
        let screen = await open()
        choose("ultrafast", on: screen)
        drafts.selectNoMemory(true)
        drafts.setDraftText(key: DraftKey.newSession, text: "When does the pool open?")

        drafts.clearAfterSend(key: DraftKey.newSession)

        XCTAssertNil(draft.sessionType)
        XCTAssertNil(draft.noMemory)
        let next = await open()
        XCTAssertEqual(next.selectedSessionTypeId, "home")
        XCTAssertNil(next.selectedModel)
    }

    func testAKindChosenWithNothingTypedIsNotKept() async {
        await prepare()
        choose("ultrafast", on: await open())

        let next = await open()

        XCTAssertEqual(next.selectedSessionTypeId, "home")
        XCTAssertNil(draft.sessionType)
    }

    func testAKindWithTypedTextComesBackWithIt() async {
        await prepare()
        choose("ultrafast", on: await open())
        drafts.setDraftText(key: DraftKey.newSession, text: "abc")

        let next = await open()

        XCTAssertEqual(next.selectedSessionTypeId, "ultrafast")
        XCTAssertEqual(draft.text, "abc")
    }

    func testAnAskedKindHoldsForThatOpeningOnly() async {
        await prepare()

        let asked = await open(asked: "ultrafast")
        XCTAssertEqual(asked.selectedSessionTypeId, "ultrafast")

        let next = await open()
        XCTAssertEqual(next.selectedSessionTypeId, "home")
    }

    func testAnAskedKindTakesOverTheTextAlreadyThere() async {
        await prepare()
        choose("research", on: await open())
        drafts.setDraftText(key: DraftKey.newSession, text: "abc")

        let asked = await open(asked: "ultrafast")

        XCTAssertEqual(asked.selectedSessionTypeId, "ultrafast")
        XCTAssertEqual(draft.sessionType, "ultrafast")
        XCTAssertEqual(draft.text, "abc")
    }

    func testAnEmptyRowFromAnotherDeviceChangesNoChoice() async {
        let api = ListingDraftsApi()
        let drafts = DraftStore(api: api)
        drafts.applyDefaults { $0.sessionType = "research" }
        api.rows = [
            Draft(
                key: DraftKey.newSession, text: "", sessionType: "ultrafast", workingDir: nil, updatedAt: nil,
                version: 9)
        ]

        await drafts.syncFromServer()

        XCTAssertEqual(drafts.draft(for: DraftKey.newSession).sessionType, "research")
    }

    func testAFirstMessagePutBackBringsItsKind() async {
        let outbox = OutboxStore(api: FakeOutboxSending(), storage: OutboxInMemoryStorage())
        outbox.enqueue(
            OutboxEntry(
                clientMessageId: "m1",
                target: .newSession(
                    agent: "vm", sessionType: "ultrafast", workingDir: nil, model: nil, thinking: nil),
                text: "When does the pool open?"))

        outbox.putBackInComposer(id: "m1", drafts: drafts)

        XCTAssertEqual(draft.sessionType, "ultrafast")
        XCTAssertEqual(draft.text, "When does the pool open?")
    }
}

private final class ListingDraftsApi: DraftsFetching, @unchecked Sendable {
    var rows: [Draft] = []

    func getDrafts() async throws -> [Draft] { rows }
    func putDraft(
        key: String, text: String, deviceId: String?, sessionType: String?, workingDir: String?, model: String?,
        thinking: String?, noMemory: Bool?
    ) async throws -> DraftWriteResult {
        DraftWriteResult(key: key, version: 1, previousText: nil)
    }
    func deleteDraft(key: String) async throws -> PaiDraftDeleteResult {
        PaiDraftDeleteResult(key: key, version: 1, previousText: nil)
    }
    func addDraftAttachment(key: String, file: PaiFileUpload, id: String) async throws -> DraftAttachment {
        throw PaiError.transport("not used")
    }
    func removeDraftAttachment(key: String, attachmentId: String) async throws {}
    func setDraftAttachmentReadAs(key: String, attachmentId: String, readAs: String) async throws -> DraftAttachment {
        throw PaiError.transport("not used")
    }
    func getDraftAttachmentText(key: String, attachmentId: String) async throws -> DraftAttachmentText {
        throw PaiError.transport("not used")
    }
}
