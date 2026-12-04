import XCTest

@testable import PAIKit

/// The retention rule lives in `SettingsStore` — the list it caps is the one the settings screen
/// renders and the one that persists. These tests hold the seam between it and the audio: an
/// evicted entry's bytes must go with it, and nothing else may delete them.
@MainActor
final class RecordingsStoreTests: XCTestCase {

    private func meta(id: String) -> RecordingMeta {
        RecordingMeta(timestampMs: Double(id) ?? 0, durationMs: 1000)
    }

    private func makeSettings(_ storage: InMemorySettingsStorage) -> SettingsStore {
        let factory = try! PaiRequestFactory(
            baseURL: "https://example.invalid", deviceName: "Test iPhone", tokenProvider: { nil })
        return SettingsStore(apiClient: PaiApiClient(requestFactory: factory), storage: storage)
    }

    func testEvictingAnEntryDeletesItsAudio() async throws {
        let audioStorage = FakeRecordingAudioStorage()
        let library = RecordingAudioLibrary(storage: audioStorage)
        let settings = makeSettings(InMemorySettingsStorage())
        settings.onRecordingEvicted = { meta in
            Task { await library.delete(id: meta.id) }
        }

        // One past the cap, so exactly one entry falls off the end.
        for index in 1...(SettingsStore.maxRecordings + 1) {
            let entry = meta(id: String(index))
            try await library.save(id: entry.id, audio: Data())
            settings.saveRecording(entry)
        }

        // The eviction hook hops through a Task, so wait for the effect rather than assuming it
        // has already run.
        let deadline = ContinuousClock().now + .seconds(5)
        while ContinuousClock().now < deadline {
            if await !audioStorage.deletedIds.isEmpty { break }
            try? await Task.sleep(nanoseconds: 2_000_000)
        }

        let deleted = await audioStorage.deletedIds
        XCTAssertEqual(settings.recordings.count, SettingsStore.maxRecordings)
        XCTAssertEqual(
            deleted, ["1"],
            "the oldest entry's audio must go with it — bytes cannot outlive their metadata")
    }

    /// A composer's Earlier list shows its own kind; the retention cap counts each kind apart, so
    /// a busy session composer does not push the Todos recordings out.
    func testTheListFiltersByKindAndEachKindKeepsItsOwnNewest() {
        let settings = makeSettings(InMemorySettingsStorage())
        let todosKey = DraftKey.local("todos-compose")
        settings.saveRecording(RecordingMeta(timestampMs: 1, durationMs: 1000, draftKey: todosKey))
        for index in 2...(SettingsStore.maxRecordings + 2) {
            settings.saveRecording(
                RecordingMeta(timestampMs: Double(index), durationMs: 1000, draftKey: "session-uuid"))
        }
        settings.saveRecording(RecordingMeta(timestampMs: 99, durationMs: 1000))

        XCTAssertEqual(settings.recordings(of: .todos).map(\.id), ["1"])
        XCTAssertEqual(settings.recordings(of: .session).count, SettingsStore.maxRecordings)
        XCTAssertEqual(settings.recordings(of: .standalone).map(\.id), ["99"])
        XCTAssertEqual(settings.recordings(of: nil).count, SettingsStore.maxRecordings + 2)
        XCTAssertTrue(settings.recordings(of: .diary).isEmpty)
    }

    func testTheDraftKeySurvivesStorageAndATranscriptUpdate() throws {
        let entry = RecordingMeta(timestampMs: 5, durationMs: 1000, draftKey: SelfReportStore.dictationKey)
        let decoded = try JSONDecoder().decode(RecordingMeta.self, from: JSONEncoder().encode(entry))
        XCTAssertEqual(decoded.kind, .diary)
        XCTAssertEqual(decoded.withTranscript("words", source: .batch, complete: true).kind, .diary)
        let old = try JSONDecoder().decode(
            RecordingMeta.self, from: Data(#"{"timestampMs":1,"durationMs":2}"#.utf8))
        XCTAssertEqual(old.kind, .standalone)
    }

    func testSavingAudioDoesNotItselfKeepAList() async throws {
        // The whole point of the split: this type holds no list, so it cannot disagree with the
        // one that is displayed. Saving twelve without any metadata means twelve stored blobs and
        // no eviction, because nothing here knows about a cap.
        let audioStorage = FakeRecordingAudioStorage()
        let library = RecordingAudioLibrary(storage: audioStorage)

        for index in 1...12 {
            try await library.save(id: String(index), audio: Data())
        }

        let saved = await audioStorage.savedIds
        let deleted = await audioStorage.deletedIds
        XCTAssertEqual(saved.count, 12)
        XCTAssertTrue(deleted.isEmpty)
    }

    func testMetaWithOnlyRequiredFieldsRoundTripsThroughJSON() async throws {
        let minimal = RecordingMeta(timestampMs: 0, durationMs: 500)
        let data = try JSONEncoder().encode(minimal)
        let decoded = try JSONDecoder().decode(RecordingMeta.self, from: data)
        XCTAssertEqual(decoded, minimal)
        XCTAssertNil(decoded.transcript)
    }

    /// The list is stored as one array, so a single entry an earlier build wrote — with an end
    /// reason and fields this one no longer has — must not make the whole list fail to decode and
    /// read as empty.
    func testAnOlderEntryWithARetiredEndReasonStillDecodesInTheList() async throws {
        let stored = Data(
            """
            [{"timestampMs": 1798610000000, "durationMs": 8420, "sampleRate": 24000, "rawSampleRate": 48000,
              "rawStored": true, "endedBy": "silence",
              "silence": {"enabled": true, "threshold": 0.02, "durationMs": 1500, "triggered": true},
              "transcript": "kept"},
             {"timestampMs": 1798600000000, "durationMs": 1000, "endedBy": "user"}]
            """.utf8)
        let decoded = try JSONDecoder().decode([RecordingMeta].self, from: stored)
        XCTAssertEqual(decoded.count, 2)
        XCTAssertNil(decoded[0].endedBy)
        XCTAssertEqual(decoded[0].transcript, "kept")
        XCTAssertEqual(decoded[1].endedBy, .user)
    }
}

actor FakeRecordingAudioStorage: RecordingAudioStorage {
    private(set) var savedIds: [String] = []
    private(set) var deletedIds: [String] = []

    func save(id: String, audio: Data) async throws {
        savedIds.append(id)
    }

    func delete(id: String) async {
        deletedIds.append(id)
    }
}
