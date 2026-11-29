import XCTest

@testable import PAIKit

private actor FakeUsageApi: PlaybackUsageApiClient {
    var refusal: PaiError?
    func refuse(with error: PaiError?) { refusal = error }

    func getPlaybackMonthUsage() async throws -> PlaybackMonthUsage {
        if let refusal { throw refusal }
        return try JSONDecoder().decode(PlaybackMonthUsage.self, from: Data(PaiFixtures.playbackMonthUsage.utf8))
    }
}

@MainActor
final class PlaybackUsageStoreTests: XCTestCase {
    func testTheMonthLoadsAndARefusedReadKeepsTheLastOne() async {
        let api = FakeUsageApi()
        let store = PlaybackUsageStore(api: api)
        await store.load()
        XCTAssertEqual(store.usage?.totalChars, 412_000)
        XCTAssertNil(store.loadError)

        await api.refuse(with: .transport("offline"))
        await store.load()
        XCTAssertNotNil(store.loadError)
        XCTAssertEqual(store.usage?.totalChars, 412_000)
    }
}
