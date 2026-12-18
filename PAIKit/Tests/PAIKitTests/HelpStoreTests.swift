import Foundation
import XCTest

@testable import PAIKit

/// What a person signing in should get: the guide once per identity on this phone, a dismissal that
/// sticks, nothing remembered from a failed load, and no help about an app they cannot open here.
@MainActor
final class HelpStoreTests: XCTestCase {
    private struct FakeApi: HelpApiClient {
        let answer: @Sendable () throws -> HelpDocument
        func getHelp() async throws -> HelpDocument { try answer() }
    }

    private struct Offline: Error {}

    private func guestDocument() throws -> HelpDocument {
        try JSONDecoder().decode(HelpDocument.self, from: Data(PaiFixtures.helpGuest.utf8))
    }

    private func store(_ storage: SettingsKeyValueStore, failing: Bool = false) throws -> HelpStore {
        let document = try guestDocument()
        return HelpStore(
            api: FakeApi { if failing { throw Offline() } else { return document } }, storage: storage)
    }

    func testTheGuideOpensOnceAndStaysDismissedForThatPerson() async throws {
        let storage = SettingsInMemoryKeyValueStore()
        let first = try store(storage)
        await first.offerGuide(to: "alex")
        XCTAssertTrue(first.isGuideShowing)
        first.dismissGuide(identity: "alex")
        XCTAssertFalse(first.isGuideShowing)

        let relaunched = try store(storage)
        await relaunched.offerGuide(to: "alex")
        XCTAssertFalse(relaunched.isGuideShowing)

        await relaunched.offerGuide(to: "sam")
        XCTAssertTrue(relaunched.isGuideShowing, "another person signing in on this phone still gets it")
    }

    /// A link that brought the app up is what the person came for: the guide stays away and is
    /// offered again at the next start.
    func testAGuideHeldBackForALinkShowsNothingAndRemembersNothing() async throws {
        let storage = SettingsInMemoryKeyValueStore()
        let held = try store(storage)
        await held.offerGuide(to: "alex", holdingBack: { true })
        XCTAssertFalse(held.isGuideShowing)
        XCTAssertFalse(held.guideSeen(by: "alex"))

        let next = try store(storage)
        await next.offerGuide(to: "alex")
        XCTAssertTrue(next.isGuideShowing)
    }

    func testAFailedLoadShowsNothingAndRemembersNothing() async throws {
        let storage = SettingsInMemoryKeyValueStore()
        let offline = try store(storage, failing: true)
        await offline.offerGuide(to: "alex")
        XCTAssertFalse(offline.isGuideShowing)
        XCTAssertNotNil(offline.loadError)

        let online = try store(storage)
        await online.offerGuide(to: "alex")
        XCTAssertTrue(online.isGuideShowing)
    }

    func testHelpLeavesOutAppsThePersonCannotOpenHere() async throws {
        let entries = [
            HelpEntry(id: "plain", name: "Plain", text: "No app.", symbol: nil, app: nil),
            HelpEntry(id: "todos", name: "Todos", text: "Every person.", symbol: "app:todos", app: "todos"),
            HelpEntry(id: "notes", name: "Notes", text: "Owner only.", symbol: "app:notes", app: "notes"),
            HelpEntry(id: "elsewhere", name: "Elsewhere", text: "No such app here.", symbol: nil, app: "no-such-app"),
        ]
        let guest = HelpStore.entries(entries, for: Capabilities(role: .guest)).map(\.id)
        XCTAssertEqual(guest, ["plain", "todos"])
        let owner = HelpStore.entries(entries, for: Capabilities(role: .owner)).map(\.id)
        XCTAssertEqual(owner, ["plain", "todos", "notes"])

        let onlyApps = HelpSection(id: "apps", title: "Apps", lead: "", entries: [entries[2]])
        XCTAssertTrue(HelpStore.sections([onlyApps], for: Capabilities(role: .guest)).isEmpty)
    }

    func testTheServedAnswersDecode() async throws {
        let guest = try guestDocument()
        XCTAssertFalse(guest.guide.isEmpty)
        XCTAssertFalse(guest.sections.isEmpty)
        let owner = try JSONDecoder().decode(HelpDocument.self, from: Data(PaiFixtures.helpOwner.utf8))
        XCTAssertFalse(owner.guide.isEmpty)
    }
}
