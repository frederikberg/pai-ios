import XCTest

@testable import PAIKit

/// Same shape as `VoiceUplinkSessionTests`' own fake — an actor because `send`/`receive` are
/// called from whichever isolation context `ComputerCallSession`'s own tasks run on.
private actor FakeComputerCallTransport: VoiceSocketTransportProtocol {
    private(set) var sentFrames: [VoiceUpFrame] = []
    private(set) var sentAudioFrames: [Data] = []
    private var toReceive: [VoiceSocketMessage] = []
    private var pendingReceives: [CheckedContinuation<VoiceSocketMessage, Error>] = []
    /// Set by `failReceives` when no `receive()` call is suspended yet to fail directly — the
    /// next call to `receive()`, whenever it happens, throws this instead of waiting. Without
    /// this, a `failReceives` that races ahead of `receiveLoop`'s own next `receive()` call would
    /// otherwise be silently lost.
    private var pendingFailureDetail: String??

    func connect(url: URL) async throws {}

    func send(_ frame: VoiceUpFrame) async throws {
        sentFrames.append(frame)
    }

    func sendAudio(_ data: Data) async throws {
        sentAudioFrames.append(data)
    }

    func receive() async throws -> VoiceSocketMessage {
        if let detail = pendingFailureDetail {
            pendingFailureDetail = nil
            throw VoiceSocketTransportError.connectionLost(reason: detail)
        }
        if !toReceive.isEmpty {
            return toReceive.removeFirst()
        }
        return try await withCheckedThrowingContinuation { pendingReceives.append($0) }
    }

    private(set) var closeCodes: [Int] = []

    func close(code: Int, reason: String?) async {
        closeCodes.append(code)
    }

    func enqueue(_ message: VoiceSocketMessage) {
        if let continuation = pendingReceives.first {
            pendingReceives.removeFirst()
            continuation.resume(returning: message)
        } else {
            toReceive.append(message)
        }
    }

    /// Fails every future `receive()` the way a lost connection does — matching
    /// `URLSessionVoiceSocketTransport`'s own translation of a dead socket.
    func failReceives(detail: String?) {
        if let continuation = pendingReceives.first {
            pendingReceives.removeFirst()
            continuation.resume(throwing: VoiceSocketTransportError.connectionLost(reason: detail))
        } else {
            pendingFailureDetail = .some(detail)
        }
    }
}

/// Collects what the call reports, so a test can assert on the sequence rather than on whether
/// a closure happened to be called. `@unchecked Sendable` for the same reason the fake transport
/// is an actor: the feedback closure is `@Sendable` and fires from whichever context the
/// session's own tasks run on.
private final class FeedbackCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [FeedbackEvent] = []

    var events: [FeedbackEvent] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func record(_ event: FeedbackEvent) {
        lock.lock()
        storage.append(event)
        lock.unlock()
    }
}

@MainActor
final class ComputerCallSessionTests: XCTestCase {

    private func waitUntil(timeout: TimeInterval = 2, _ condition: () async -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while await !condition(), Date() < deadline {
            await Task.yield()
        }
    }

    private func makeSession(
        transport: FakeComputerCallTransport, feedback: FeedbackCollector? = nil
    ) -> ComputerCallSession {
        makeSession(transports: TransportSequence([transport]), feedback: feedback)
    }

    private func makeSession(
        transports: TransportSequence, feedback: FeedbackCollector? = nil, now: (@Sendable () -> Date)? = nil
    ) -> ComputerCallSession {
        ComputerCallSession(
            dependencies: ComputerCallDependencies(
                makeTransport: { transports.next() },
                socketURL: { URL(string: "wss://pai.example.com/api/voice/socket")! },
                authToken: { "token" },
                now: now ?? Date.init,
                // Short, never zero: a no-op `sleep` turns the liveness watchdog's own loop into
                // a hot spin that starves the cooperative pool, and the suite then hangs rather
                // than failing. This collapses the reconnect backoff to something a test can
                // wait through while leaving every loop genuinely suspending.
                sleep: { _ in try? await Task.sleep(for: .milliseconds(5)) },
                feedback: { event in feedback?.record(event) }
            ))
    }

    /// A call runs with the phone in a pocket, so a drop and its recovery have to reach the user
    /// as a cue and a notification — the same channel a dictation take already reports on. This
    /// asserts the pair and their order: a recovery announced with no drop before it would be a
    /// banner about nothing.
    func testADropAndItsRecoveryAreBothReported() async {
        let transport = FakeComputerCallTransport()
        let feedback = FeedbackCollector()
        let session = makeSession(transport: transport, feedback: feedback)

        let startTask = Task { await session.start() }
        await transport.enqueue(
            .control(
                .ready(resumeToken: "r1", busOwner: .computer, resumed: false, sessionId: nil, silenceAllowed: false)))
        await waitUntil { session.connectionState == .active }

        await transport.failReceives(detail: "dropped")
        await waitUntil { session.connectionState == .reconnecting }
        await transport.enqueue(
            .control(
                .ready(resumeToken: "r2", busOwner: .computer, resumed: true, sessionId: nil, silenceAllowed: false)))
        await waitUntil { feedback.events.contains(.reconnected) }

        XCTAssertEqual(
            feedback.events, [.connectionDropped(reason: "dropped"), .reconnected],
            "expected exactly one drop and one recovery, in that order")

        await session.end()
        _ = await startTask.value
    }

    /// The call ending while nobody is looking is the case this whole channel exists for — and
    /// it is the one a screen cannot cover, because by then there may be no screen.
    func testTheBackendHangingUpIsReported() async {
        let transport = FakeComputerCallTransport()
        let feedback = FeedbackCollector()
        let session = makeSession(transport: transport, feedback: feedback)

        let startTask = Task { await session.start() }
        await transport.enqueue(
            .control(
                .ready(resumeToken: "r1", busOwner: .computer, resumed: false, sessionId: nil, silenceAllowed: false)))
        await waitUntil { session.connectionState == .active }

        await transport.failReceives(detail: "close 1000 call closed by the server")
        await waitUntil { session.connectionState == .idle }

        XCTAssertEqual(feedback.events, [.callEndedUnexpectedly(hadUnsentText: false)])

        _ = await startTask.value
    }

    /// Ending it himself is not an event to be told about — he is holding the phone.
    func testEndingTheCallFromHereReportsNothing() async {
        let transport = FakeComputerCallTransport()
        let feedback = FeedbackCollector()
        let session = makeSession(transport: transport, feedback: feedback)

        let startTask = Task { await session.start() }
        await transport.enqueue(
            .control(
                .ready(resumeToken: "r1", busOwner: .computer, resumed: false, sessionId: nil, silenceAllowed: false)))
        await waitUntil { session.connectionState == .active }

        await session.end()
        _ = await startTask.value

        XCTAssertTrue(feedback.events.isEmpty)
    }

    /// `hello` must name no draft — that absence, plus an audio downlink, is what the backend's
    /// own `_build_engine` reads as "give this bus to Computer" rather than a dictation sink.
    func testHelloCarriesNoDraftKey() async {
        let transport = FakeComputerCallTransport()
        let session = makeSession(transport: transport)

        let startTask = Task { await session.start() }
        await waitUntil { await !transport.sentFrames.isEmpty }

        let frames = await transport.sentFrames
        guard
            case let .hello(transportName, caps, _, resumeToken, draftKey, connectSession, _, _, _) =
                frames.first
        else {
            return XCTFail("expected a hello frame, got \(String(describing: frames.first))")
        }
        XCTAssertEqual(transportName, "ios")
        XCTAssertTrue(caps.audioDownlink)
        XCTAssertNil(resumeToken)
        XCTAssertNil(draftKey)
        // An ordinary call reaches Computer first — only the launcher's call tiles and a
        // composer's "Call this session" name a session here.
        XCTAssertNil(connectSession)

        await session.end()
        _ = await startTask.value
    }

    /// The launcher's call tiles and a composer's "Call this session" ask for a PAI session's
    /// call mode directly, skipping Computer and the spoken round trip. The backend reads this on
    /// a FRESH bus only, so it is carried on the session rather than on one connect.
    func testConnectingIntoASessionNamesItInHello() async {
        let transport = FakeComputerCallTransport()
        let session = makeSession(transport: transport)

        let startTask = Task { await session.start(connectSession: "s-42") }
        await waitUntil { await !transport.sentFrames.isEmpty }

        let frames = await transport.sentFrames
        guard case let .hello(_, _, _, _, draftKey, connectSession, _, _, _) = frames.first else {
            return XCTFail("expected a hello frame, got \(String(describing: frames.first))")
        }
        XCTAssertEqual(connectSession, "s-42")
        // Still no draft key: this bus is a call, not a dictation sink, and `_build_engine`
        // checks the draft key first.
        XCTAssertNil(draftKey)
        XCTAssertEqual(session.directSessionId, "s-42")

        await session.end()
        _ = await startTask.value
    }

    /// A session's call reads the gate (its close ends the take into the draft), so a call bus
    /// opens it once; Computer reads none, so a Computer bus never gets one.
    func testOnlyASessionsCallOpensTheGate() async {
        let transport = FakeComputerCallTransport()
        let session = makeSession(transport: transport)

        let startTask = Task { await session.start() }
        await transport.enqueue(
            .control(
                .ready(resumeToken: "r1", busOwner: .computer, resumed: false, sessionId: nil, silenceAllowed: false)))
        await waitUntil { session.connectionState == .active }
        await transport.enqueue(
            .control(
                .state(busOwner: .computer, phase: "listening", sessionId: nil, checkpoint: nil, silenceAllowed: false))
        )
        await waitUntil { session.phase == "listening" }
        let beforeCall = await transport.sentFrames
        XCTAssertFalse(beforeCall.contains { if case .gate = $0 { true } else { false } })

        await transport.enqueue(
            .control(
                .state(busOwner: .call, phase: "recording", sessionId: "s-1", checkpoint: nil, silenceAllowed: false)))
        await waitUntil { await transport.sentFrames.contains(.gate(open: true, reason: "button")) }
        let frames = await transport.sentFrames
        XCTAssertEqual(
            frames.filter { if case .gate = $0 { true } else { false } }, [.gate(open: true, reason: "button")])

        await session.end()
        _ = await startTask.value
    }

    /// A control tapped on the call face has to reach the backend as the frame its own protocol
    /// names — this is the seam where a wrong key or a wrong `type` would simply be ignored
    /// server-side, with the button looking like it worked.
    func testACommandIsSentAsTheProtocolsOwnFrame() async throws {
        let transport = FakeComputerCallTransport()
        let session = makeSession(transport: transport)

        let startTask = Task { await session.start() }
        await transport.enqueue(
            .control(
                .ready(resumeToken: "r1", busOwner: .call, resumed: false, sessionId: "s-1", silenceAllowed: false)))
        await waitUntil { session.connectionState == .active }

        await session.send(command: .start)
        await waitUntil { await transport.sentFrames.contains(.command(.start)) }

        // Decoded rather than string-compared: `JSONSerialization` does not promise key order,
        // and the backend reads fields by name.
        let encoded = try XCTUnwrap(VoiceUpFrame.command(.start).encoded().data(using: .utf8))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: String])
        XCTAssertEqual(object, ["type": "command", "kind": "start"])

        await session.end()
        _ = await startTask.value
    }

    /// Computer's own engine acts on none of the call's kinds, so a frame sent while it owns the
    /// bus is one the backend reads and discards. Dropping it here is what keeps "the screen
    /// offers a control" and "the control does something" the same claim.
    func testACallCommandIsNotSentWhileComputerOwnsTheBus() async {
        let transport = FakeComputerCallTransport()
        let session = makeSession(transport: transport)

        let startTask = Task { await session.start() }
        await transport.enqueue(
            .control(
                .ready(resumeToken: "r1", busOwner: .computer, resumed: false, sessionId: nil, silenceAllowed: false)))
        await waitUntil { session.connectionState == .active }
        let before = await transport.sentFrames.count

        await session.send(command: .wake)

        let after = await transport.sentFrames.count
        XCTAssertEqual(before, after)

        // Stop halts Computer's own reply, so it does reach Computer.
        await session.send(command: .stop)
        let frames = await transport.sentFrames
        XCTAssertEqual(frames.last, .command(.stop))

        await session.end()
        _ = await startTask.value
    }

    /// A `state` frame updates the published phase/owner/session — what the view renders,
    /// including the switchboard moving this bus into a PAI session's own call mode.
    func testStateFrameUpdatesPhaseOwnerAndSession() async {
        let transport = FakeComputerCallTransport()
        let session = makeSession(transport: transport)

        let startTask = Task { await session.start() }
        await transport.enqueue(
            .control(
                .ready(resumeToken: "r1", busOwner: .computer, resumed: false, sessionId: nil, silenceAllowed: false)))
        await waitUntil { session.connectionState == .active }

        await transport.enqueue(
            .control(
                .state(
                    busOwner: .call, phase: "recording", sessionId: "session-9", checkpoint: nil, silenceAllowed: false)
            ))
        await waitUntil { session.busOwner == .call }

        XCTAssertEqual(session.phase, "recording")
        XCTAssertEqual(session.sessionId, "session-9")

        await session.end()
        _ = await startTask.value
    }

    /// A call-recording target for `onAudioDown`/`onClearRequested`, both `@Sendable` closure
    /// properties — an `actor`, matching `ArcSubagentLookupTests.CallRecorder`'s own shape,
    /// rather than a captured local `var` a `@Sendable` closure cannot mutate.
    private actor EventRecorder {
        private(set) var audioDown: [(ref: Int, pcm: Data)] = []
        private(set) var clearCount = 0
        func recordAudioDown(ref: Int, pcm: Data) { audioDown.append((ref, pcm)) }
        func recordClear() { clearCount += 1 }
    }

    /// A downlink audio frame is handed to the app-side player, never buffered here.
    func testDownlinkAudioIsForwardedToThePlayer() async {
        let transport = FakeComputerCallTransport()
        let session = makeSession(transport: transport)
        let recorder = EventRecorder()
        session.onAudioDown = { ref, pcm in Task { await recorder.recordAudioDown(ref: ref, pcm: pcm) } }

        let startTask = Task { await session.start() }
        await transport.enqueue(
            .control(
                .ready(resumeToken: "r1", busOwner: .computer, resumed: false, sessionId: nil, silenceAllowed: false)))
        await waitUntil { session.connectionState == .active }

        await transport.enqueue(.audio(ref: 3, pcm: Data([1, 2, 3, 4])))
        await waitUntil { await !recorder.audioDown.isEmpty }

        let received = await recorder.audioDown
        XCTAssertEqual(received.first?.ref, 3)
        XCTAssertEqual(received.first?.pcm, Data([1, 2, 3, 4]))

        await session.end()
        _ = await startTask.value
    }

    /// A `clear` frame (a barge-in) tells the app to drop buffered playback right now.
    func testClearFrameRequestsPlaybackDrop() async {
        let transport = FakeComputerCallTransport()
        let session = makeSession(transport: transport)
        let recorder = EventRecorder()
        session.onClearRequested = { Task { await recorder.recordClear() } }

        let startTask = Task { await session.start() }
        await transport.enqueue(
            .control(
                .ready(resumeToken: "r1", busOwner: .computer, resumed: false, sessionId: nil, silenceAllowed: false)))
        await waitUntil { session.connectionState == .active }

        await transport.enqueue(.control(.clear))
        await waitUntil { await recorder.clearCount > 0 }

        let clearCount = await recorder.clearCount
        XCTAssertEqual(clearCount, 1)

        await session.end()
        _ = await startTask.value
    }

    /// `notePlayed` is the real-playback receipt the backend's own barge-in tracking depends on —
    /// forwarded verbatim as a `played` frame.
    func testNotePlayedSendsAPlayedFrame() async {
        let transport = FakeComputerCallTransport()
        let session = makeSession(transport: transport)

        let startTask = Task { await session.start() }
        await transport.enqueue(
            .control(
                .ready(resumeToken: "r1", busOwner: .computer, resumed: false, sessionId: nil, silenceAllowed: false)))
        await waitUntil { session.connectionState == .active }

        await session.notePlayed(ref: 7)
        await waitUntil {
            await transport.sentFrames.contains {
                if case .played(let r) = $0 { return r == 7 }; return false
            }
        }

        let frames = await transport.sentFrames
        XCTAssertTrue(
            frames.contains {
                if case .played(let r) = $0 { return r == 7 }; return false
            })

        await session.end()
        _ = await startTask.value
    }

    /// A normal WebSocket closure (code 1000 — Computer saying "end", or the idle timeout) ends
    /// the call outright rather than being retried as an ordinary drop.
    func testAServerClosureEndsTheCallRatherThanReconnecting() async {
        let transport = FakeComputerCallTransport()
        let session = makeSession(transport: transport)

        let startTask = Task { await session.start() }
        await transport.enqueue(
            .control(
                .ready(resumeToken: "r1", busOwner: .computer, resumed: false, sessionId: nil, silenceAllowed: false)))
        await waitUntil { session.connectionState == .active }

        await transport.failReceives(detail: "close 1000: computer ended the call")
        await waitUntil { session.connectionState == .idle }

        XCTAssertEqual(session.lastEndReason, .serverClosed)
        _ = await startTask.value
    }

    /// An ordinary connection loss (no close code — a phone losing signal) moves to
    /// `.reconnecting` rather than ending the call.
    /// Real (unoverridden) reconnect/watchdog delays on purpose: `handleConnectionLost` sets
    /// `.reconnecting` synchronously, before either timer ever runs, and `end()` cancels both
    /// tasks well before their real multi-second delays would fire — overriding `sleep` to a
    /// true no-op instead turns the watchdog's own `while true { sleep; check }` loop into a
    /// tight spin with no real suspension in it, which starves this test's own task of CPU for
    /// tens of seconds rather than speeding anything up.
    func testAnOrdinaryDropReconnectsRatherThanEnding() async {
        let transport = FakeComputerCallTransport()
        let session = makeSession(transport: transport)

        let startTask = Task { await session.start() }
        await transport.enqueue(
            .control(
                .ready(resumeToken: "r1", busOwner: .computer, resumed: false, sessionId: nil, silenceAllowed: false)))
        await waitUntil { session.connectionState == .active }

        await transport.failReceives(detail: nil)
        await waitUntil { session.connectionState == .reconnecting }

        XCTAssertEqual(session.connectionState, .reconnecting)
        XCTAssertNil(session.lastEndReason)

        await session.end()
        _ = await startTask.value
    }

    /// Ending a session's call sends `gate close` then `bye`, and closes the transport.
    func testEndSendsGateCloseAndBye() async {
        let transport = FakeComputerCallTransport()
        let session = makeSession(transport: transport)

        let startTask = Task { await session.start(connectSession: "s-1") }
        await transport.enqueue(
            .control(
                .ready(resumeToken: "r1", busOwner: .call, resumed: false, sessionId: nil, silenceAllowed: false)))
        await waitUntil { session.connectionState == .active }

        await session.end()
        _ = await startTask.value

        let frames = await transport.sentFrames
        guard frames.count >= 4 else { return XCTFail("expected hello, gate open, gate close, bye") }
        guard case .gate(false, _, _, _, _) = frames[frames.count - 2] else {
            return XCTFail("expected a gate-close frame before bye, got \(frames[frames.count - 2])")
        }
        guard case .bye = frames.last else {
            return XCTFail("expected a bye frame, got \(String(describing: frames.last))")
        }
        XCTAssertEqual(session.connectionState, .idle)
        XCTAssertEqual(session.lastEndReason, .user)
    }

    /// `ready.resumed == true` must NOT resend `gate open` — the bus/engine never detached, so
    /// re-opening it would be wrong, not just redundant. Mirrors
    /// `VoiceUplinkSessionTests.testAResumedReadyDoesNotResendGateOpen`.
    func testAResumedReadyDoesNotResendGateOpen() async {
        let transport = FakeComputerCallTransport()
        let session = makeSession(transport: transport)

        let startTask = Task { await session.start(connectSession: "s-1") }
        await transport.enqueue(
            .control(
                .ready(resumeToken: "r1", busOwner: .call, resumed: false, sessionId: nil, silenceAllowed: false)))
        await waitUntil { await transport.sentFrames.count >= 2 }

        await transport.enqueue(
            .control(
                .ready(resumeToken: "r2", busOwner: .call, resumed: true, sessionId: nil, silenceAllowed: false)))
        // A ping after it: its pong proves the ready was handled before the frames are counted.
        await transport.enqueue(.control(.ping))
        await waitUntil { await transport.sentFrames.contains(.pong) }

        let frames = await transport.sentFrames
        XCTAssertEqual(
            frames.filter { if case .gate = $0 { true } else { false } }.count, 1,
            "a resumed ready must not send a second gate frame")

        await session.end()
        _ = await startTask.value
    }

    /// The wire `seq` counter restarts at 0 on EVERY `ready`, including a resumed one — the same
    /// fix `VoiceUplinkSessionTests.testSeqRestartsAtZeroOnAResumedReadyToo` proves for dictation,
    /// here for Computer's own uplink.
    func testSeqRestartsAtZeroOnAResumedReadyToo() async {
        let transport = FakeComputerCallTransport()
        let session = makeSession(transport: transport)

        let startTask = Task { await session.start() }
        await transport.enqueue(
            .control(
                .ready(resumeToken: "r1", busOwner: .computer, resumed: false, sessionId: nil, silenceAllowed: false)))
        await waitUntil { session.connectionState == .active }

        await session.sendMicChunk(pcm16le: [1, 2, 3])
        await waitUntil { await transport.sentAudioFrames.count >= 1 }

        // A rotated token on the SAME bus — the case a token-comparison inference would have
        // misread as a fresh bus.
        await transport.enqueue(
            .control(
                .ready(resumeToken: "r2", busOwner: .computer, resumed: true, sessionId: nil, silenceAllowed: false)))
        for _ in 0..<20 { await Task.yield() }

        await session.sendMicChunk(pcm16le: [4, 5, 6])
        await waitUntil { await transport.sentAudioFrames.count >= 2 }

        let expected = VoiceSocketProtocol.packUplinkAudio(seq: 0, sampleOffset: 3, pcm16le: [4, 5, 6])
        let sentAudio = await transport.sentAudioFrames
        XCTAssertEqual(
            sentAudio.last, expected,
            "seq must restart at 0 on the new socket even though the bus resumed")

        await session.end()
        _ = await startTask.value
    }

    // MARK: - Turn mode

    private func startTurnCall(
        _ session: ComputerCallSession, _ transport: FakeComputerCallTransport
    ) async -> Task<Void, Never> {
        let startTask = Task { await session.start(mode: .turn) }
        await transport.enqueue(
            .control(
                .ready(resumeToken: "r1", busOwner: .computer, resumed: false, sessionId: nil, silenceAllowed: false)))
        await waitUntil { session.connectionState == .active }
        return startTask
    }

    private func turnTexts(_ frames: [VoiceUpFrame]) -> [(id: String, text: String)] {
        frames.compactMap { frame in
            if case let .turnText(id, text, _) = frame { return (id, text) }
            return nil
        }
    }

    /// A typed or dictated turn reaches the socket as `turn_text` and is listed once, however
    /// often it has to be sent before the server confirms it.
    func testATextTurnIsSentAsTurnTextAndListedOnce() async throws {
        let transport = FakeComputerCallTransport()
        let session = makeSession(transport: transport)
        let startTask = await startTurnCall(session, transport)

        let id = await session.submitTurn(text: "what is on today", pressedAt: Date())
        await waitUntil { await !self.turnTexts(transport.sentFrames).isEmpty }
        let firstSends = turnTexts(await transport.sentFrames)
        XCTAssertEqual(firstSends.map(\.text), ["what is on today"])

        // A reconnect before the answer sends it again under the same id.
        await transport.failReceives(detail: "dropped")
        await waitUntil { session.connectionState == .reconnecting }
        await transport.enqueue(
            .control(
                .ready(resumeToken: "r2", busOwner: .computer, resumed: true, sessionId: nil, silenceAllowed: false)))
        await waitUntil { await self.turnTexts(transport.sentFrames).count == 2 }
        let allSends = turnTexts(await transport.sentFrames)
        XCTAssertEqual(Set(allSends.map(\.id)), [id])

        await transport.enqueue(.control(.turn(id: id, state: .taken, error: nil, duplicate: false)))
        await transport.enqueue(.control(.turn(id: id, state: .taken, error: nil, duplicate: true)))
        await transport.enqueue(.control(.heard(text: "what is on today")))
        await waitUntil { session.turns.rows.first?.heard == true }

        XCTAssertEqual(session.turns.rows.count, 1)
        XCTAssertEqual(session.turns.rows.first?.state, .sent)
        XCTAssertFalse(session.hasUnconfirmedTurns)

        let encoded = try XCTUnwrap(
            VoiceUpFrame.turnText(id: id, text: "what is on today", agoS: 1.26).encoded().data(using: .utf8))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertEqual(object["type"] as? String, "turn_text")
        XCTAssertEqual(object["id"] as? String, id)
        XCTAssertEqual(object["text"] as? String, "what is on today")
        XCTAssertEqual(object["ago_s"] as? Double, 1.3)

        await session.end()
        _ = await startTask.value
    }

    /// In turn mode the Computer socket hears no audio of his and no gate; the hello says why.
    func testTurnModeDeclaresTextTurnsAndSendsNoAudio() async {
        let transport = FakeComputerCallTransport()
        let session = makeSession(transport: transport)
        let startTask = await startTurnCall(session, transport)

        await session.sendMicChunk(pcm16le: [1, 2, 3])
        let frames = await transport.sentFrames
        guard case let .hello(_, caps, _, _, _, _, _, _, _) = frames.first else {
            return XCTFail("expected a hello first")
        }
        XCTAssertTrue(caps.textTurns)
        XCTAssertFalse(
            frames.contains {
                if case .gate = $0 { return true }; return false
            })
        let audio = await transport.sentAudioFrames
        XCTAssertTrue(audio.isEmpty)

        await session.end()
        _ = await startTask.value
    }

    /// The capability follows the bus: inside a session's call the phone streams as always, and
    /// back with Computer it declares text turns again; the switch to Auto declares it off.
    func testTheCapabilityFollowsTheBusAndTheSwitch() async {
        let transport = FakeComputerCallTransport()
        let session = makeSession(transport: transport)
        let startTask = await startTurnCall(session, transport)

        await transport.enqueue(
            .control(
                .state(busOwner: .call, phase: "recording", sessionId: "s-1", checkpoint: nil, silenceAllowed: false)))
        await waitUntil { await transport.sentFrames.contains(.caps(textTurns: false)) }
        await transport.enqueue(
            .control(
                .state(busOwner: .computer, phase: "listening", sessionId: nil, checkpoint: nil, silenceAllowed: false))
        )
        await waitUntil { await transport.sentFrames.contains(.caps(textTurns: true)) }

        await session.setMode(.auto)
        let frames = await transport.sentFrames
        XCTAssertEqual(frames.last, .caps(textTurns: false))
        let gateOpens = frames.filter { $0 == .gate(open: true, reason: "button") }.count
        XCTAssertEqual(gateOpens, 1, "a bus opens its gate once, when it first streams")

        await session.end()
        _ = await startTask.value
    }

    /// A turn the server will never take goes back to the field with the reason; so does every
    /// turn still unconfirmed when the call ends, oldest first.
    func testTurnsThatWillNotBeTakenComeBackToTheField() async {
        let transport = FakeComputerCallTransport()
        let session = makeSession(transport: transport)
        let returned = ReturnedTurns()
        session.onTurnsReturned = { texts, line in returned.record(texts, line) }
        let startTask = await startTurnCall(session, transport)

        let late = await session.submitTurn(text: "too old", pressedAt: Date().addingTimeInterval(-200))
        await transport.enqueue(.control(.turn(id: late, state: .late, error: nil, duplicate: false)))
        await waitUntil { !returned.calls.isEmpty }
        XCTAssertEqual(returned.calls.first?.texts, ["too old"])
        XCTAssertEqual(returned.calls.first?.line, ComputerTurnRules.lateMessage)
        XCTAssertTrue(session.turns.rows.isEmpty)

        await session.submitTurn(text: "first", pressedAt: Date())
        await session.submitTurn(text: "second", pressedAt: Date())
        await session.end()
        XCTAssertEqual(returned.calls.last?.texts, ["first", "second"])
        XCTAssertFalse(session.hasUnconfirmedTurns)
        _ = await startTask.value
    }

    /// Computer's sentences and his heard turn fill the list in Auto mode too.
    func testSaidAndHeardFillTheList() async {
        let transport = FakeComputerCallTransport()
        let session = makeSession(transport: transport)
        let startTask = Task { await session.start() }
        await transport.enqueue(
            .control(
                .ready(resumeToken: "r1", busOwner: .computer, resumed: false, sessionId: nil, silenceAllowed: false)))
        await transport.enqueue(.control(.heard(text: "hello")))
        await transport.enqueue(.control(.said(text: "Hi.")))
        await transport.enqueue(.control(.said(text: "Hi.")))
        await transport.enqueue(
            .control(
                .state(busOwner: .computer, phase: "listening", sessionId: nil, checkpoint: nil, silenceAllowed: false))
        )
        await waitUntil { session.turns.rows.last?.state == .done }

        XCTAssertEqual(session.turns.rows.map(\.text), ["hello", "Hi."])

        await session.end()
        _ = await startTask.value
    }

    /// What Computer says while no socket is attached never reaches this phone, so a drop in the
    /// middle of an answer marks the list where words may be missing; a drop while Computer only
    /// listens loses nothing and says nothing.
    func testADropWhileComputerSpeaksMarksTheList() async {
        for (phase, noted) in [("speaking", true), ("listening", false)] {
            let transport = FakeComputerCallTransport()
            let session = makeSession(transport: transport)
            let startTask = Task { await session.start() }
            await transport.enqueue(
                .control(
                    .ready(
                        resumeToken: "r1", busOwner: .computer, resumed: false, sessionId: nil, silenceAllowed: false)))
            await transport.enqueue(.control(.said(text: "S1")))
            await transport.enqueue(
                .control(
                    .state(busOwner: .computer, phase: phase, sessionId: nil, checkpoint: nil, silenceAllowed: false))
            )
            await waitUntil { session.phase == phase && !session.turns.rows.isEmpty }

            await transport.failReceives(detail: nil)
            await waitUntil { session.connectionState == .reconnecting }

            XCTAssertEqual(session.turns.rows.last?.text == ComputerTurnLog.dropNote, noted, phase)
            await session.end()
            _ = await startTask.value
        }
    }

    func testTheTurnFramesDecode() async {
        XCTAssertEqual(
            VoiceDownFrame.decode(#"{"type":"turn","id":"t1","state":"rejected","error":"too_long"}"#),
            .turn(id: "t1", state: .rejected, error: "too_long", duplicate: false))
        XCTAssertEqual(
            VoiceDownFrame.decode(#"{"type":"turn","id":"t1","state":"taken","duplicate":true}"#),
            .turn(id: "t1", state: .taken, error: nil, duplicate: true))
        XCTAssertEqual(VoiceDownFrame.decode(#"{"type":"said","text":"Done."}"#), .said(text: "Done."))
        XCTAssertEqual(VoiceDownFrame.decode(#"{"type":"heard","text":"hi"}"#), .heard(text: "hi"))
        XCTAssertEqual(VoiceDownFrame.decode(#"{"type":"line","text":"x"}"#), .unrecognized(type: "line"))
    }
}

// MARK: - Sockets replaced, calls ended by the server, an open turn across a fresh bus

extension ComputerCallSessionTests {
    /// A socket that went silent is replaced, and the old one may still end later — the server
    /// closes it once the new socket has taken the bus over. That late end belongs to a socket
    /// the call already gave up and must not end or reconnect the call it was replaced in.
    func testTheEndOfAReplacedSocketDoesNotTouchTheCall() async {
        let first = FakeComputerCallTransport()
        let second = FakeComputerCallTransport()
        let clock = TestClock()
        let session = makeSession(transports: TransportSequence([first, second]), now: { clock.now })

        let startTask = Task { await session.start() }
        await first.enqueue(
            .control(
                .ready(resumeToken: "r1", busOwner: .computer, resumed: false, sessionId: nil, silenceAllowed: false)))
        await waitUntil { session.connectionState == .active }

        clock.advance(by: 60)
        await waitUntil { await !second.sentFrames.isEmpty }
        let closeCodes = await first.closeCodes
        XCTAssertEqual(closeCodes, [1001], "the silent socket is closed, not left open")

        await second.enqueue(
            .control(
                .ready(resumeToken: "r1", busOwner: .computer, resumed: true, sessionId: nil, silenceAllowed: false)))
        await waitUntil { session.connectionState == .active }
        await first.failReceives(detail: "close 1000: taken over")
        await waitUntil(timeout: 0.5) { session.connectionState != .active }

        XCTAssertEqual(session.connectionState, .active)
        XCTAssertNil(session.lastEndReason)

        await session.end()
        _ = await startTask.value
    }

    /// The server ends the bus on 1000, 1013, 1012 and every 4xxx; 1011 (a missed ping) and 1006
    /// (a dead socket) are drops the call comes back from.
    func testTheServerEndsTheCallOnItsOwnCloseCodesAndDropsItOnTheOthers() async {
        let cases: [(detail: String, ends: Bool)] = [
            ("close 1000: goodbye", true),
            ("close 1012: service restart", true),
            ("close 1013: computer unavailable", true),
            ("close 4001: sign-in revoked", true),
            ("close 4403", true),
            ("close 1011: ping timeout", false),
            ("close 1006", false),
        ]
        for (detail, ends) in cases {
            let transport = FakeComputerCallTransport()
            let session = makeSession(transport: transport)
            let startTask = Task { await session.start() }
            await transport.enqueue(
                .control(
                    .ready(
                        resumeToken: "r1", busOwner: .computer, resumed: false, sessionId: nil, silenceAllowed: false)))
            await waitUntil { session.connectionState == .active }

            await transport.failReceives(detail: detail)
            await waitUntil { session.connectionState != .active }

            XCTAssertEqual(session.connectionState, ends ? .idle : .reconnecting, detail)
            XCTAssertEqual(session.lastEndReason, ends ? .serverClosed : nil, detail)
            await session.end()
            _ = await startTask.value
        }
    }

    /// A fresh bus forgets that his voice turn is open, and an open turn is what keeps Computer
    /// from speaking into it; the turn is declared again. A sent turn closes it for good.
    func testAnOpenVoiceTurnIsDeclaredAgainOnAFreshBus() async {
        let transport = FakeComputerCallTransport()
        let session = makeSession(transport: transport)
        let startTask = Task { await session.start(mode: .turn) }
        await transport.enqueue(
            .control(
                .ready(resumeToken: "r1", busOwner: .computer, resumed: false, sessionId: nil, silenceAllowed: false)))
        await waitUntil { session.connectionState == .active }
        let opens = { await transport.sentFrames.filter { $0 == .command(.turnOpen) }.count }

        await session.noteVoiceTurn(open: true)
        await transport.failReceives(detail: "dropped")
        await waitUntil { session.connectionState == .reconnecting }
        await transport.enqueue(
            .control(
                .ready(resumeToken: "r2", busOwner: .computer, resumed: false, sessionId: nil, silenceAllowed: false)))
        await waitUntil { await opens() == 2 }
        let reopened = await opens()
        XCTAssertEqual(reopened, 2)

        await session.submitTurn(text: "done", pressedAt: Date())
        await transport.failReceives(detail: "dropped")
        await waitUntil { session.connectionState == .reconnecting }
        await transport.enqueue(
            .control(
                .ready(resumeToken: "r3", busOwner: .computer, resumed: false, sessionId: nil, silenceAllowed: false)))
        await waitUntil { await self.turnTextCount(transport) == 2 }
        let afterSend = await opens()
        XCTAssertEqual(afterSend, 2, "a sent turn is no longer open")

        await session.end()
        _ = await startTask.value
    }

    private func turnTextCount(_ transport: FakeComputerCallTransport) async -> Int {
        await transport.sentFrames.filter { if case .turnText = $0 { true } else { false } }.count
    }
}

/// Hands out the fakes in order, one per connect; the last one again once they run out.
private final class TransportSequence: @unchecked Sendable {
    private let lock = NSLock()
    private var remaining: [FakeComputerCallTransport]

    init(_ transports: [FakeComputerCallTransport]) {
        remaining = transports
    }

    func next() -> FakeComputerCallTransport {
        lock.lock()
        defer { lock.unlock() }
        return remaining.count > 1 ? remaining.removeFirst() : remaining[0]
    }
}

/// A clock a test moves by hand, read by the session's watchdog.
private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = Date(timeIntervalSince1970: 1_000)

    var now: Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func advance(by seconds: TimeInterval) {
        lock.lock()
        current = current.addingTimeInterval(seconds)
        lock.unlock()
    }
}

/// What `onTurnsReturned` was called with, in order.
@MainActor
private final class ReturnedTurns {
    private(set) var calls: [(texts: [String], line: String)] = []

    func record(_ texts: [String], _ line: String) {
        calls.append((texts, line))
    }
}
