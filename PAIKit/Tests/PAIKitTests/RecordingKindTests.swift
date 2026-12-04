import XCTest

@testable import PAIKit

final class RecordingKindTests: XCTestCase {
    /// The kinds that record on the screen are exactly Todos, feedback and the diary: a session,
    /// the new-session composer and a recording with no draft stay in place.
    func testOnlyTodosFeedbackAndDiaryRecordOnTheScreen() {
        let keys: [(String?, RecordingKind)] = [
            (DraftKey.local("todos-compose"), .todos),
            (FeedbackWords.draftKey(sessionId: "s1"), .feedback),
            (SelfReportStore.dictationKey, .diary),
            ("0b9f3c1e-0000-4000-8000-000000000000", .session),
            (DraftKey.newSession, .session),
            (nil, .standalone),
        ]
        for (key, kind) in keys {
            XCTAssertEqual(RecordingKind.of(draftKey: key), kind, key ?? "nil")
            XCTAssertEqual(kind.recordsOnScreen, [.todos, .feedback, .diary].contains(kind), key ?? "nil")
        }
    }

    func testDictatedMarkersAreStripped() {
        XCTAssertEqual(VoiceRecordingResult.withoutSttMarkers("stt-rec: buy milk\n"), "buy milk")
        XCTAssertEqual(VoiceRecordingResult.withoutSttMarkers("typed stt-rec: and said"), "typed and said")
    }
}
