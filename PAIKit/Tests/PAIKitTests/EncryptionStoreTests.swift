import Foundation
import XCTest

@testable import PAIKit

private actor FakeKeyApi: E2EKeyApi {
    var stored: E2EServerKey?
    private(set) var gets = 0
    private(set) var puts = 0

    init(stored: E2EServerKey? = nil) { self.stored = stored }

    func set(_ key: E2EServerKey?) { stored = key }

    func getE2EKey() async throws -> E2EServerKey? {
        gets += 1
        return stored
    }

    func putE2EKey(_ upload: E2EKey.Upload) async throws -> E2EServerKey {
        puts += 1
        if let stored, stored.kid != upload.kid { throw PaiError.detail("a key exists", statusCode: 409) }
        let key = E2EServerKey(kid: upload.kid, publicKey: upload.publicKey, wrappedPrivate: upload.wrappedPrivate)
        stored = key
        return key
    }
}

@MainActor
final class EncryptionStoreTests: XCTestCase {
    private func serverKey(_ key: E2EKey) -> E2EServerKey {
        let upload = key.upload
        return E2EServerKey(kid: upload.kid, publicKey: upload.publicKey, wrappedPrivate: upload.wrappedPrivate)
    }

    /// The key entered on one launch opens things on the next without a network, and belongs to
    /// the person it was entered for.
    func testAnEnteredKeyIsKeptForItsPersonAndDroppedForAnother() async throws {
        let key = E2EKey.generate()
        let vault = InMemoryE2EKeyVault()
        let first = EncryptionStore(vault: vault)
        first.connect(FakeKeyApi(stored: serverKey(key)))
        first.signedIn(as: "user-1")
        var told: [E2EKey?] = []
        first.onKeyChange = { told.append($0) }
        try await first.enter("  " + E2EKeyText.text(of: key.secret) + "\n")
        XCTAssertEqual(first.key, key)
        XCTAssertEqual(told, [key])

        let relaunched = EncryptionStore(vault: vault)
        XCTAssertEqual(relaunched.key, key)
        relaunched.signedIn(as: "user-1")
        XCTAssertEqual(relaunched.key, key)
        relaunched.signedIn(as: "user-2")
        XCTAssertNil(relaunched.key)
        XCTAssertNil(EncryptionStore(vault: vault).key)
    }

    /// A key that is not the person's is refused before anything is unwrapped or kept, and a
    /// mistyped one before the server is asked at all.
    func testSomeoneElsesKeyAndAMistypedKeyAreRefused() async throws {
        let api = FakeKeyApi(stored: serverKey(E2EKey.generate()))
        let store = EncryptionStore(vault: InMemoryE2EKeyVault())
        store.connect(api)
        do {
            try await store.enter(E2EKeyText.text(of: E2EKey.generate().secret))
            XCTFail("another key was taken")
        } catch {
            XCTAssertEqual(error.message, "This is not your key.")
        }
        XCTAssertNil(store.key)

        var text = Array(E2EKeyText.text(of: E2EKey.generate().secret))
        text[15] = text[15] == "A" ? "B" : "A"
        let getsBefore = await api.gets
        do {
            try await store.enter(String(text))
            XCTFail("a mistyped key was taken")
        } catch {
            XCTAssertEqual(error.message, E2EKeyText.Problem.wrongCheck.message)
        }
        let getsAfter = await api.gets
        XCTAssertEqual(getsAfter, getsBefore)
    }

    /// A key made while another already exists is not kept: everything sealed with it would be
    /// refused by the server.
    func testASecondKeyIsNotKept() async {
        let store = EncryptionStore(vault: InMemoryE2EKeyVault())
        store.connect(FakeKeyApi(stored: serverKey(E2EKey.generate())))
        do {
            try await store.create(E2EKey.generate())
            XCTFail("a second key was stored")
        } catch {
            XCTAssertTrue(error.message.contains("already"))
        }
        XCTAssertNil(store.key)
        if case .exists = store.server {} else { XCTFail("the server's key is not known: \(store.server)") }
    }

    /// A key the server refuses is never handed back to be shown; one it takes is already kept
    /// and shown again from its text form. A refused key is not retried.
    func testAKeyIsStoredBeforeItIsShownAndARefusedOneNever() async throws {
        let refusing = EncryptionStore(vault: InMemoryE2EKeyVault())
        refusing.connect(FakeKeyApi(stored: serverKey(E2EKey.generate())))
        do {
            _ = try await refusing.makeKey()
            XCTFail("a key the server refused was returned")
        } catch {
            XCTAssertTrue(error.message.contains("already"))
        }
        XCTAssertNil(refusing.key)
        XCTAssertNil(refusing.keyText)

        let api = FakeKeyApi()
        let store = EncryptionStore(vault: InMemoryE2EKeyVault())
        store.connect(api)
        let made = try await store.makeKey()
        let puts = await api.puts
        XCTAssertEqual(puts, 1)
        XCTAssertEqual(store.key, made)
        XCTAssertEqual(store.keyText, E2EKeyText.text(of: made.secret))
        let stored = await api.stored
        XCTAssertEqual(stored?.kid, made.kid)
    }

    /// An answer that never arrived leaves the server possibly holding the key, so the try after
    /// it sends that same key and not a new one the server would refuse.
    func testAKeyWhoseAnswerWasLostIsSentAgainNotReplaced() async throws {
        let api = LossyKeyApi()
        let store = EncryptionStore(vault: InMemoryE2EKeyVault())
        store.connect(api)
        do {
            _ = try await store.makeKey()
            XCTFail("the first answer was lost")
        } catch {}
        XCTAssertNil(store.key)
        let made = try await store.makeKey()
        let sent = await api.sent
        XCTAssertEqual(sent.map(\.kid), [made.kid, made.kid])
    }

    /// A 404 may come from a wrong address or a proxy, so it never takes the key off the phone;
    /// only the server naming another key does.
    func testOnlyAnotherKeyIdTakesTheKeyOffThePhone() async throws {
        let key = E2EKey.generate()
        let api = FakeKeyApi(stored: serverKey(key))
        let store = EncryptionStore(vault: InMemoryE2EKeyVault())
        store.connect(api)
        try await store.enter(E2EKeyText.text(of: key.secret))

        await api.set(nil)
        await store.refresh()
        XCTAssertEqual(store.key, key)
        XCTAssertEqual(store.server, .none)

        await api.set(serverKey(E2EKey.generate()))
        await store.refresh()
        XCTAssertNil(store.key)
    }
}

private actor LossyKeyApi: E2EKeyApi {
    private(set) var sent: [E2EKey.Upload] = []

    func getE2EKey() async throws -> E2EServerKey? { nil }

    func putE2EKey(_ upload: E2EKey.Upload) async throws -> E2EServerKey {
        sent.append(upload)
        if sent.count == 1 { throw PaiError.transport("connection lost") }
        return E2EServerKey(kid: upload.kid, publicKey: upload.publicKey, wrappedPrivate: upload.wrappedPrivate)
    }
}
