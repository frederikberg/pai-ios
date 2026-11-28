import XCTest

@testable import PAIKit

private actor FakeWeatherApi: WeatherApiClient {
    var answer: WeatherResponse
    private(set) var pictureRequests = 0

    init(answer: WeatherResponse) { self.answer = answer }

    func set(_ answer: WeatherResponse) { self.answer = answer }

    private var failing = false

    func fail(_ failing: Bool) { self.failing = failing }

    func getWeather() async throws -> WeatherResponse {
        if failing { throw PaiError.transport("offline") }
        return answer
    }

    func getWeatherRadarPicture(size: Int) async throws -> Data? {
        pictureRequests += 1
        return Data("png".utf8)
    }
}

/// The radar picture belongs to the answer it came with.
@MainActor
final class WeatherStoreTests: XCTestCase {
    private func answer(picture: String?) -> WeatherResponse {
        WeatherResponse(
            location: nil, computedAt: "2026-11-17T15:00:00+00:00", now: WeatherNow(chance: 0, verdict: .dry),
            later: WeatherLater(chance: 0, verdict: .dry), radarPictureAt: picture, attribution: "")
    }

    func testAnAnswerWithAPictureLoadsItAndOneWithoutClearsIt() async {
        let api = FakeWeatherApi(answer: answer(picture: "2026-11-17T15:30:00+00:00"))
        let store = WeatherStore(api: api)

        await store.load()
        XCTAssertEqual(store.radarPicture, Data("png".utf8))

        await api.set(answer(picture: nil))
        await store.load()
        XCTAssertNil(store.radarPicture)
        let requests = await api.pictureRequests
        XCTAssertEqual(requests, 1)
    }

    /// A read that fails keeps the answer and says since when; once the answer is half an hour
    /// old a failed read drops it, and the next good read clears the line.
    func testAFailedReadKeepsTheAnswerUnderItsAgeAndDropsItAfterHalfAnHour() async {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let clock = TestClock(start)
        let api = FakeWeatherApi(answer: answer(picture: "2026-11-17T15:30:00+00:00"))
        let store = WeatherStore(api: api, clock: { clock.now })
        await store.load()
        XCTAssertNotNil(store.weather)
        XCTAssertNil(store.staleSince)

        await api.fail(true)
        clock.now = start.addingTimeInterval(29 * 60)
        await store.load()
        XCTAssertNotNil(store.weather)
        XCTAssertNotNil(store.radarPicture)
        XCTAssertEqual(store.staleSince, start)
        XCTAssertNotNil(store.errorMessage)

        clock.now = start.addingTimeInterval(31 * 60)
        await store.load()
        XCTAssertNil(store.weather)
        XCTAssertNil(store.radarPicture)
        XCTAssertEqual(store.staleSince, start)

        await api.fail(false)
        await store.load()
        XCTAssertNotNil(store.weather)
        XCTAssertNil(store.staleSince)
        XCTAssertNil(store.errorMessage)
    }

    /// An answer in which no source said anything does not replace one that did.
    func testAnAnswerThatKnowsNothingCountsAsAFailedRead() async {
        let api = FakeWeatherApi(answer: answer(picture: nil))
        let store = WeatherStore(api: api)
        await store.load()
        let silent = WeatherResponse(
            location: nil, computedAt: "2026-11-17T15:05:00+00:00",
            now: WeatherNow(chance: nil, verdict: .unknown, reason: .sourceUnavailable),
            later: WeatherLater(chance: nil, verdict: .unknown, reason: .sourceUnavailable), radarPictureAt: nil,
            attribution: "")
        await api.set(silent)
        await store.load()
        XCTAssertEqual(store.weather?.now.verdict, .dry)
        XCTAssertNotNil(store.staleSince)
    }
}

/// A clock a test moves by hand.
private final class TestClock: @unchecked Sendable {
    var now: Date
    init(_ now: Date) { self.now = now }
}
