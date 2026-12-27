import XCTest

@testable import PAIKit

/// The conversation the start screen puts in front of the person: a blocked session's question
/// and title, never a sign-in prompt or a session that is not waiting.
final class WaitingConversationTests: XCTestCase {

    func testWaitingConversationFindsABlockedSession() {
        let session = makeSession(displayState: .blocked, blockerKind: .choicePrompt, title: "Train to Hamburg")
        let waiting = WaitingConversationRule.first(sessions: [session])
        XCTAssertEqual(waiting?.sessionId, session.id)
        XCTAssertEqual(waiting?.title, "Train to Hamburg")
    }

    func testWaitingConversationSkipsALoginRequiredBlocker() {
        let session = makeSession(displayState: .blocked, blockerKind: .loginRequired, title: "Signed out")
        XCTAssertNil(WaitingConversationRule.first(sessions: [session]))
    }

    func testWaitingConversationSkipsSessionsThatAreNotBlocked() {
        let session = makeSession(displayState: .working, blockerKind: nil, title: "Working")
        XCTAssertNil(WaitingConversationRule.first(sessions: [session]))
    }

    func testWaitingConversationSkipsAHiddenSession() {
        let hidden = makeSession(
            displayState: .blocked, blockerKind: .choicePrompt, title: "Hidden", hiddenAt: "2026-12-27T09:00:00Z")
        XCTAssertNil(WaitingConversationRule.first(sessions: [hidden]))
        let visible = makeSession(displayState: .blocked, blockerKind: .choicePrompt, title: "Visible")
        XCTAssertEqual(WaitingConversationRule.first(sessions: [hidden, visible])?.title, "Visible")
    }

    func testWaitingConversationUsesTheBlockersQuestion() {
        let session = makeSession(
            displayState: .blocked, blockerKind: .choicePrompt, title: "Train",
            question: "Which connection should I note down?"
        )
        let waiting = WaitingConversationRule.first(sessions: [session])
        XCTAssertEqual(waiting?.question, "Which connection should I note down?")
    }

    func testWaitingConversationFallsBackToTheTitleWhenThereIsNoQuestion() {
        let session = makeSession(
            displayState: .blocked, blockerKind: .choicePrompt, title: "My session", question: nil)
        let waiting = WaitingConversationRule.first(sessions: [session])
        XCTAssertEqual(waiting?.question, "My session")
    }

    private func makeSession(
        displayState: DisplayState,
        blockerKind: BlockerKind?,
        title: String,
        question: String? = "What should I do?",
        hiddenAt: String? = nil
    ) -> Session {
        let blocker = blockerKind.map { kind in
            Blocker(kind: kind, question: question ?? "", options: [])
        }
        return Session(
            id: "session-1", sessionType: "default", status: .active, state: .ready,
            blocker: blocker, displayState: displayState,
            title: title, titleLocked: nil, initialMessage: nil, sessionTokens: 0,
            claudeSessionId: nil, idleTimeoutMinutes: nil, effectiveIdleTimeoutMinutes: nil,
            cseId: nil, createdAt: "2026-12-27T10:00:00Z", updatedAt: "2026-12-27T10:00:00Z",
            lastActivityAt: "2026-12-27T10:00:00Z", workingDir: nil, agent: nil, kind: nil,
            parentSessionId: nil, subagentName: nil, subagentType: nil, subagentDescription: nil,
            remoteControl: nil, discovered: nil, projectId: nil, phaseId: nil, projectName: nil,
            hiddenAt: hiddenAt
        )
    }
}
