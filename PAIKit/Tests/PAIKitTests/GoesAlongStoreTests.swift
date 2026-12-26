import XCTest

@testable import PAIKit

/// What goes along with a new session's first message: taking things off and back with their answer
/// lines, and Send waiting for the change that is still on its way.
@MainActor
final class GoesAlongStoreTests: XCTestCase {

    /// The server's side of a move: who owns the items, numbered on past what the slot holds.
    private final class Server: GoesAlongApiClient, OpenItemsApiClient, @unchecked Sendable {
        var items: [OpenItem] = []
        var refuses = false
        /// A report's move waits here until released.
        var hold = false
        var held: CheckedContinuation<Void, Never>?
        var parked: [DynamicReport] = []

        private func move(to target: TransferTarget, where mine: (OpenItem) -> Bool) throws {
            if refuses { throw PaiError.transport("offline") }
            var top = items.filter { $0.owner.kind == .new }.compactMap(\.number).max() ?? 0
            items = items.map { old in
                guard mine(old) else { return old }
                var number: Int?
                if target == .newSession {
                    top += 1
                    number = top
                }
                return OpenItem(
                    id: old.id, label: number.map { "D\($0)" }, number: number, title: old.title, pick: old.pick,
                    owner: OpenItemOwner(kind: target == .newSession ? .new : .nobody), report: old.report)
            }
        }

        func transferDynamicReport(id: String, to target: TransferTarget) async throws -> DynamicReport {
            if hold { await withCheckedContinuation { held = $0 } }
            try move(to: target) { $0.report?.id == id }
            return DynamicReport(
                id: id, title: "Plan", sessionId: nil, sessionTitle: nil, url: "", createdAt: "", updatedAt: "")
        }

        func transferOpenItem(id: String, to target: TransferTarget) async throws -> OpenItem {
            try move(to: target) { $0.id == id }
            return items.first { $0.id == id }!
        }

        func listSlotReports() async throws -> DynamicReportsResponse { DynamicReportsResponse(reports: parked) }
        func getOpenItems() async throws -> OpenItemsResponse { OpenItemsResponse(items: items) }
        func answerDecision(
            sessionId: String, number: Int, answer: String, updatedAt: String, clientMessageId: String
        ) async throws {}
        func reopenOpenItem(id: String) async throws -> OpenItem { throw PaiError.transport("unused") }
        func pickOpenItem(id: String, pick: String?) async throws -> OpenItem { throw PaiError.transport("unused") }
        func dismissOpenItem(id: String) async throws -> OpenItem { throw PaiError.transport("unused") }
        func todoOpenItem(id: String) async throws -> OpenItem { throw PaiError.transport("unused") }
    }

    private struct Drafts: DraftsFetching {
        func getDrafts() async throws -> [Draft] { [] }
        func putDraft(
            key: String, text: String, deviceId: String?, sessionType: String?, workingDir: String?, model: String?,
            thinking: String?, noMemory: Bool?
        ) async throws -> DraftWriteResult {
            DraftWriteResult(key: key, version: 1, previousText: nil)
        }
        func deleteDraft(key: String) async throws -> PaiDraftDeleteResult { throw PaiError.transport("unused") }
        func addDraftAttachment(key: String, file: PaiFileUpload, id: String) async throws -> DraftAttachment {
            throw PaiError.transport("unused")
        }
        func removeDraftAttachment(key: String, attachmentId: String) async throws {}
        func setDraftAttachmentReadAs(key: String, attachmentId: String, readAs: String) async throws
            -> DraftAttachment
        { throw PaiError.transport("unused") }
        func getDraftAttachmentText(key: String, attachmentId: String) async throws -> DraftAttachmentText {
            throw PaiError.transport("unused")
        }
    }

    private static let message = "About the garden:\nD1: South bed\nand quickly\nD2: Yes\nD3: the book\n"

    private let server = Server()
    private var drafts: DraftStore!
    private var openItems: OpenItemsStore!
    private var toasts: ToastCenter!

    private var text: String { drafts.draft(for: DraftKey.newSession).text }

    private func slotItem(_ number: Int, pick: String, report: String? = nil) -> OpenItem {
        OpenItem(
            id: "i\(number)", label: "D\(number)", number: number, title: "Q\(number)", pick: pick,
            owner: OpenItemOwner(kind: .new), report: report.map { OpenItemReport(id: $0, title: "Plan") })
    }

    private func makeStore(
        session: Session? = nil, settleTimeout: Duration = .seconds(10)
    ) async -> GoesAlongStore {
        server.items = [
            slotItem(1, pick: "South bed", report: "r"), slotItem(2, pick: "Yes", report: "r"),
            slotItem(3, pick: "the book"),
        ]
        drafts = listedDraftStore(api: Drafts())
        toasts = ToastCenter()
        openItems = OpenItemsStore(api: server, capabilities: { Capabilities(role: .owner) })
        await openItems.refresh()
        return GoesAlongStore(
            api: server, openItems: openItems, drafts: drafts, toasts: toasts,
            offer: SessionOfferStore(storage: nil), capabilities: { Capabilities(role: .owner) }, awaitKnown: {},
            session: { _ in session }, settleTimeout: settleTimeout)
    }

    func testTheBlockListsEachReportOnceWithWhatItBringsAndOnlyTheQuestionsOfNoReport() async {
        let store = await makeStore()
        server.parked = [
            DynamicReport(
                id: "r", title: "Plan", sessionId: nil, sessionTitle: nil, url: "", createdAt: "", updatedAt: "",
                owner: OpenItemOwner(kind: .new))
        ]
        await store.refresh()

        XCTAssertEqual(store.things, [.report("r"), .item("i3")])
        XCTAssertEqual(
            GoesAlongStore.reportLine(store.items(inReport: "r"), draft: "D2: Yes"),
            "Report · 1 of 2 questions answered")
    }

    func testTakingOffTakesTheLinesAndUndoBringsThemBackUnderTheNumbersTheyHaveNow() async {
        let store = await makeStore()
        drafts.setDraftText(key: DraftKey.newSession, text: Self.message)

        let taken = await store.takeOff([.report("r")])
        XCTAssertEqual(text, "About the garden:\nand quickly\nD3: the book\n")
        await taken?.undo()

        // The question that stayed kept D3, so the two came back as D4 and D5, in their old places.
        XCTAssertEqual(text, "About the garden:\nD4: South bed\nand quickly\nD5: Yes\nD3: the book\n")
    }

    func testUndoAfterTypingKeepsWhatWasTypedAndAddsTheLinesAfterIt() async {
        let store = await makeStore()
        drafts.setDraftText(key: DraftKey.newSession, text: Self.message)

        let taken = await store.takeOff([.item("i3")])
        drafts.setDraftText(key: DraftKey.newSession, text: "a new thought")
        await taken?.undo()

        XCTAssertEqual(text, "a new thought\nD3: the book\n")
    }

    func testARefusedTakeOffLeavesTheMessageAndTheThingAsTheyWere() async {
        let store = await makeStore()
        drafts.setDraftText(key: DraftKey.newSession, text: Self.message)
        server.refuses = true

        let taken = await store.takeOff([.item("i3")])

        XCTAssertNil(taken)
        XCTAssertEqual(text, Self.message)
        XCTAssertEqual(store.things, [.item("i3")])
        XCTAssertEqual(toasts.toasts.first?.kind, .error)
    }

    func testSendWaitsForAReportOnItsWayAndSendsNothingWhenTheServerDoesNotAnswer() async throws {
        let store = await makeStore(settleTimeout: .milliseconds(200))
        server.hold = true
        store.join(id: "r", namespace: nil, writerSessionId: nil)
        while server.held == nil { await Task.yield() }

        do {
            try await store.settled()
            XCTFail("a send went ahead of the report")
        } catch let failure as GoesAlongFailure {
            XCTAssertTrue(failure.message.contains("nothing was sent"))
        }
        server.held?.resume()
        try await store.settled()
    }

    func testARefusedJoinStopsTheSendAndTakesItsFolderOutAgain() async {
        let writer = Session(
            id: "s", sessionType: "home", status: .active, state: .ready, blocker: nil, displayState: .done,
            title: nil, titleLocked: nil, initialMessage: "hello", sessionTokens: 0, claudeSessionId: nil,
            idleTimeoutMinutes: nil, effectiveIdleTimeoutMinutes: nil, cseId: nil, createdAt: "", updatedAt: "",
            lastActivityAt: "", workingDir: "/garden", agent: "vm", kind: .conversation, parentSessionId: nil,
            subagentName: nil, subagentType: nil, subagentDescription: nil, remoteControl: true, discovered: nil,
            projectId: nil, phaseId: nil, projectName: nil)
        let store = await makeStore(session: writer)
        server.refuses = true

        let join = store.join(id: "r", namespace: nil, writerSessionId: "s")
        XCTAssertEqual(drafts.draft(for: DraftKey.newSession).workingDir, "/garden")
        do {
            try await store.settled(requiring: join)
            XCTFail("a send went without the report")
        } catch {
            XCTAssertEqual(
                (error as? GoesAlongFailure)?.message,
                "The report could not be added to your message (no connection). Nothing was sent.")
        }
        XCTAssertNil(drafts.draft(for: DraftKey.newSession).workingDir)
    }
}
