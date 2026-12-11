import Foundation
import Observation

/// Everything `ComputerCallSession` needs that this package cannot provide itself — same shape as
/// `VoiceUplinkDependencies`: closures read at call time, not values captured once.
public struct ComputerCallDependencies: Sendable {
    public var makeTransport: @Sendable () -> any VoiceSocketTransportProtocol
    public var socketURL: @Sendable () throws -> URL
    /// The bearer token this connection authenticates with — read fresh on every `hello`.
    public var authToken: @Sendable () -> String?
    public var now: @Sendable () -> Date
    public var sleep: @Sendable (Duration) async -> Void
    /// Where a drop, a recovery and an ending go — the same channel a dictation take reports on
    /// (`VoiceUplinkDependencies.feedback`), and for the same reason: a call is run with the
    /// phone in a pocket, so anything worth knowing has to reach the user without a screen.
    public var feedback: @Sendable (FeedbackEvent) -> Void
    /// The client-local gate setting, read once per call; `nil` runs the call with no gate.
    public var silenceGate: @Sendable () -> SilenceGateSettings?
    /// This phone and its current microphone, sent on every `hello`.
    public var device: @Sendable () -> VoiceDeviceInfo?
    /// One line for the voice diagnostics log.
    public var log: @Sendable (String) -> Void

    public init(
        makeTransport: @escaping @Sendable () -> any VoiceSocketTransportProtocol,
        socketURL: @escaping @Sendable () throws -> URL,
        authToken: @escaping @Sendable () -> String?,
        now: @escaping @Sendable () -> Date = Date.init,
        sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) },
        feedback: @escaping @Sendable (FeedbackEvent) -> Void = { _ in },
        silenceGate: @escaping @Sendable () -> SilenceGateSettings? = { nil },
        device: @escaping @Sendable () -> VoiceDeviceInfo? = { nil },
        log: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.makeTransport = makeTransport
        self.socketURL = socketURL
        self.authToken = authToken
        self.now = now
        self.sleep = sleep
        self.feedback = feedback
        self.silenceGate = silenceGate
        self.device = device
        self.log = log
    }
}

/// Why the call could not even attempt a connection.
public enum ComputerCallStartFailure: Error, Sendable, Equatable {
    case notAuthenticated
    case malformedBackendURL
    case other(String)
}

extension ComputerCallStartFailure {
    public var userMessage: String {
        switch self {
        case .notAuthenticated: return "You're not signed in."
        case .malformedBackendURL: return "The backend address isn't configured correctly."
        case .other(let detail): return detail
        }
    }
}

/// Why a call ended — distinct from a mid-call drop (`ComputerCallConnectionState.reconnecting`),
/// which is not an ending at all.
public enum ComputerCallEndReason: Sendable, Equatable {
    case user
    case authExpired
    case connectionLost(reason: String?)
    /// The backend ended the call itself (see `ComputerCallSession.endsCall(closeDetail:)`):
    /// Computer's goodbye, the idle end, the call's ceiling, Computer or its ear unavailable, a
    /// server going down, a refusal or a revoked sign-in. The server keeps nothing of such a call
    /// to come back to.
    case serverClosed
}

/// Mirrors `VoiceUplinkReconnectPolicy` — every drop is retried, at a backoff that grows then
/// holds, whatever its reason. A live conversation is exactly the case where giving up after a
/// few attempts would be wrong: a dead patch of signal is ordinary, not fatal.
public enum ComputerCallReconnectPolicy {
    public static let backoffSeconds = [2, 4, 8, 16, 30]

    public static func delaySeconds(forAttempt attempt: Int) -> Int {
        let index = min(max(attempt, 1), backoffSeconds.count) - 1
        return backoffSeconds[index]
    }
}

public enum ComputerCallConnectionState: Sendable, Equatable {
    case idle
    case connecting
    case active
    case reconnecting
}

/// A direct conversation with Computer over `docs/VOICE_PROTOCOL.md`'s voice socket — the
/// switchboard's own root, not a take dictating into any session's draft. `hello` carries no
/// `draft_key`, which is what the backend's own `_build_engine` reads as "give this bus to
/// Computer" (`pai_cloud.voice.router`).
///
/// Unlike `VoiceUplinkSession`, this type holds no draft/take/ledger state at all — Computer's
/// own bus has no take boundary (`docs/VOICE_PROTOCOL.md`'s `gate` is client bookkeeping only
/// here; `ComputerEngine` never overrides `on_gate`). The one thing this session owns beyond the
/// socket itself is the downlink: a binary frame is Computer's own synthesized speech, handed to
/// `onAudioDown` for the app-side player, which reports back through `notePlayed(ref:)` once it
/// has genuinely finished rendering — the receipt the backend's own barge-in tracking depends on
/// (`docs/VOICE_PROTOCOL.md`: "the client cannot lie about having played something it has not").
///
/// `@MainActor` for the same reason `VoiceUplinkSession` is: a UI-driven view model, at an event
/// rate (a ping every 5s, an audio chunk every tens of ms) nowhere near where hopping onto the
/// main actor would cost anything.
@MainActor
@Observable
public final class ComputerCallSession {
    /// Comfortably above the backend's own 5s ping interval + 5s timeout — see
    /// `VoiceUplinkSession.watchdogTimeoutSeconds` for the same reasoning.
    static let watchdogTimeoutSeconds: TimeInterval = 12

    public private(set) var connectionState: ComputerCallConnectionState = .idle
    /// `.computer` until Computer connects this bus into a PAI session's own call mode (the
    /// switchboard, `docs/VOICE_PROTOCOL.md`'s opening paragraph) — never something this session
    /// requests, only something it is told about.
    public private(set) var busOwner: VoiceBusOwner = .computer
    /// Engine-internal (`listening`/`generating`/`speaking` under Computer; `wake`/`recording`
    /// under a call this bus was switched into) — rendered, never acted on.
    public private(set) var phase: String = "listening"
    public private(set) var sessionId: String?
    public private(set) var lastNotice: (severity: String, code: String, text: String)?
    public private(set) var lastStartFailure: ComputerCallStartFailure?
    public private(set) var lastEndReason: ComputerCallEndReason?
    public private(set) var lastDisconnectDetail: String?
    /// The silence gate is holding the microphone back right now — what the screen dims for.
    public var isWithholding: Bool { gate?.isWithholding ?? false }

    /// One chunk of Computer's own synthesized speech to play, in `ref` order — the app hands
    /// this to its own player and calls `notePlayed(ref:)` once it has genuinely finished
    /// rendering, never when it is merely handed off.
    public var onAudioDown: (@Sendable (Int, Data) -> Void)?
    /// A barge-in: drop everything buffered for playback right now, without waiting for it to
    /// finish (`docs/VOICE_PROTOCOL.md`'s `clear`).
    public var onClearRequested: (@Sendable () -> Void)?

    // MARK: Turn mode

    /// How this call takes his turns; the screen's switch changes it mid-call (`setMode`).
    public private(set) var mode: ComputerCallMode = .auto
    /// What this socket last declared as `text_turns`: turn mode while Computer holds the bus.
    /// While it is set no audio and no gate go to this socket.
    public private(set) var textTurns = false
    /// His and Computer's turns, as the screen lists them. Emptied when a new call starts; kept
    /// on screen after a call ends.
    public private(set) var turns = ComputerTurnLog()
    /// His sent turns the server has not answered for yet.
    public private(set) var outbox = ComputerTurnOutbox()
    /// Turns that will not be taken, oldest first, and the line saying why — for the field. Called
    /// for a `late` or `rejected` answer and, with every unconfirmed turn, when the call ends.
    /// Called once the call is over (`connectionState` is `.idle`) for turns returned by its end.
    public var onTurnsReturned: (@MainActor ([String], String) -> Void)?
    /// Every `notice` the server sends: its code and its text.
    public var onNotice: (@MainActor (String, String) -> Void)?

    private let dependencies: ComputerCallDependencies
    private var transport: (any VoiceSocketTransportProtocol)?
    private var receiveTask: Task<Void, Never>?
    /// Counts connects. A receive loop belongs to the connect that started it: a loop left behind
    /// by a replaced socket must neither act on its frames nor treat its end as this call's drop.
    private var connectionGeneration = 0
    private var watchdogTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var reconnectAttempt = 0
    /// This socket's own frame counter — restarts at 0 on EVERY `ready`, fresh bus or resumed
    /// alike (`docs/VOICE_PROTOCOL.md`, "Framing": `seq` is scoped to this client connection,
    /// never to the bus, and always restarts at 0 on the reconnected socket even when
    /// `ready.resumed` is `true`). Computer keeps no `inFlight`/ack-watermark table to prune
    /// alongside it, unlike `VoiceUplinkSession` — nothing here reads an ack at all.
    private var nextSeq = 0
    private var sampleOffset = 0
    private var resumeToken: String?
    /// Whether this bus has had its gate opened. Only a session's call reads the gate (its close
    /// ends the take into the draft); Computer ignores it, so a Computer bus never opens one.
    private var hasOpenedGate = false
    /// His voice turn is open (`turn_open` sent, no `turn_closed`, `turn_text` or call end since).
    /// A fresh bus and a `caps` both forget it on the server, so it is said again after either.
    private var voiceTurnOpen = false
    private var lastReceiveAt: Date?
    private var isStopping = false
    private var resendTask: Task<Void, Never>?
    private var timings: [String: ComputerTurnTiming] = [:]
    /// Microphone audio dropped while the socket was down in a streaming call, reported with the
    /// `ready` that ends the drop.
    private var droppedSamples = 0
    /// Whether the `ready` about to arrive is closing a drop rather than opening a fresh call —
    /// read once and cleared, so a reconnect that itself drops again announces each recovery
    /// exactly once. `connectionState` cannot answer this: `ready` sets it to `.active` before
    /// anything downstream could read what it was.
    private var wasReconnecting = false
    /// The level gate for this call, built from the setting at start. Withholding only ever
    /// happens where the backend allows it (a session's dictation phase), never under Computer or
    /// in the wake phase, whose engines need the continuous stream.
    private var gate: SilenceGate?

    public init(dependencies: ComputerCallDependencies) {
        self.dependencies = dependencies
    }

    public var canStart: Bool { connectionState == .idle }

    /// The PAI session this call was connected straight into, if any — `nil` for an ordinary
    /// call that reached Computer first. Re-sent on every `hello`; only a fresh bus reads it.
    public private(set) var directSessionId: String?

    // MARK: - Start

    /// `mode` is the person's turn setting as this phone last read or wrote it. A call that names
    /// a session starts on that session's call, which streams whatever the mode.
    public func start(connectSession: String? = nil, mode: ComputerCallMode = .auto) async {
        guard connectionState == .idle else { return }
        directSessionId = connectSession
        self.mode = mode
        textTurns = ComputerTurnRules.textTurns(mode: mode, busOwner: connectSession == nil ? .computer : .call)
        turns = ComputerTurnLog()
        outbox = ComputerTurnOutbox()
        timings = [:]
        droppedSamples = 0
        lastStartFailure = nil
        lastEndReason = nil
        lastDisconnectDetail = nil
        lastNotice = nil
        nextSeq = 0
        sampleOffset = 0
        resumeToken = nil
        hasOpenedGate = false
        voiceTurnOpen = false
        reconnectAttempt = 0
        isStopping = false
        wasReconnecting = false
        busOwner = .computer
        phase = "listening"
        sessionId = nil
        gate = dependencies.silenceGate().map { SilenceGate(settings: $0) }

        guard let token = dependencies.authToken(), !token.isEmpty else {
            lastStartFailure = .notAuthenticated
            return
        }
        let url: URL
        do {
            url = try dependencies.socketURL()
        } catch {
            lastStartFailure = .malformedBackendURL
            return
        }

        connectionState = .connecting
        await connect(url: url, token: token)
    }

    // MARK: - Connect / reconnect

    private func connect(url: URL, token: String) async {
        let transport = dependencies.makeTransport()
        self.transport = transport
        connectionGeneration += 1
        let generation = connectionGeneration
        do {
            try await transport.connect(url: url)
            try await transport.send(
                .hello(
                    transport: VoiceSocketProtocol.transportName,
                    caps: VoiceSocketCapabilities(
                        audioDownlink: true, silenceGate: gate?.settings.enabled == true,
                        textTurns: textTurns),
                    auth: token,
                    resumeToken: resumeToken,
                    draftKey: nil,
                    connectSession: directSessionId,
                    device: dependencies.device()
                )
            )
        } catch {
            await scheduleReconnect(reason: "\(error)")
            return
        }

        lastReceiveAt = dependencies.now()
        startWatchdog()
        startResendLoop()
        receiveTask = Task { [weak self] in await self?.receiveLoop(transport, generation: generation) }
    }

    private func receiveLoop(_ transport: any VoiceSocketTransportProtocol, generation: Int) async {
        while true {
            let message: VoiceSocketMessage
            do {
                message = try await transport.receive()
            } catch {
                guard generation == connectionGeneration else { return }
                let detail: String? = {
                    if case let VoiceSocketTransportError.connectionLost(reason) = error { return reason }
                    return "\(error)"
                }()
                await handleConnectionLost(detail: detail)
                return
            }
            guard generation == connectionGeneration else {
                dependencies.log("call frame from a replaced socket dropped")
                return
            }
            lastReceiveAt = dependencies.now()
            switch message {
            case let .audio(ref, pcm):
                noteFirstAudio()
                onAudioDown?(ref, pcm)
            case let .control(frame):
                await handle(frame)
            }
        }
    }

    private func handle(_ frame: VoiceDownFrame) async {
        switch frame {
        case let .ready(newResumeToken, owner, resumed, sessId, silenceAllowed):
            resumeToken = newResumeToken
            gate?.reset()
            _ = gate?.setAllowed(silenceAllowed)
            reconnectAttempt = 0
            busOwner = owner
            sessionId = sessId
            connectionState = isStopping ? connectionState : .active
            // `seq` restarts at 0 on every socket regardless of `resumed` — see this type's own
            // `nextSeq` doc comment.
            nextSeq = 0
            if !resumed {
                sampleOffset = 0
                hasOpenedGate = false
            }
            if droppedSamples > 0 {
                dependencies.log(
                    "auto drop audio_ms=\(droppedSamples * 1000 / VoiceSocketProtocol.audioUplinkHz) resumed=\(resumed)"
                )
                droppedSamples = 0
            }
            turns.ready(resumed: resumed)
            await syncCaps()
            await openGateIfStreaming()
            await reopenVoiceTurnIfOpen(after: resumed ? "ready" : "fresh_bus")
            if wasReconnecting {
                wasReconnecting = false
                dependencies.feedback(.reconnected)
            }
            // Every turn still unconfirmed goes again, oldest first, under its own id.
            for entry in outbox.entries {
                await sendTurnText(entry)
            }
        case .ack:
            // Computer's own delivery has no draft region to gate on — nothing here reads an
            // ack watermark, unlike `VoiceUplinkSession`.
            break
        case .clear:
            turns.stopped()
            onClearRequested?()
        case let .state(owner, ph, sessId, _, silenceAllowed):
            busOwner = owner
            phase = ph
            sessionId = sessId
            if ph == "listening" {
                turns.listening()
                logTimingsWithoutAudio()
            }
            await syncCaps()
            await openGateIfStreaming()
            let wasWithholding = isWithholding
            if let output = gate?.setAllowed(silenceAllowed) {
                await sendGated(output, resumed: wasWithholding && !isWithholding)
            }
        case let .notice(severity, code, text):
            lastNotice = (severity, code, text)
            dependencies.log("call notice code=\(code) severity=\(severity) text_turns=\(textTurns)")
            onNotice?(code, text)
            if code == VoiceNoticeCode.authExpired {
                lastDisconnectDetail = text
                dependencies.feedback(.callEndedUnexpectedly(hadUnsentText: false))
                await stopInternal(reason: .authExpired)
            } else if severity == "warning" || severity == "error" {
                dependencies.feedback(.serverNotice(text))
            }
        case .ping:
            try? await transport?.send(.pong)
        case .transcript, .takeDone, .takeState:
            // A call's gate carries no take id, so none of these is ever sent for it.
            break
        case let .turn(id, state, error, duplicate):
            handleTurnAnswer(id: id, state: state, error: error, duplicate: duplicate)
        case let .heard(text):
            turns.heard(text)
        case let .said(text):
            turns.said(text)
        case .unrecognized:
            break
        }
    }

    private func handleConnectionLost(detail: String?) async {
        guard connectionState != .idle, !isStopping else { return }
        stopWatchdog()
        lastDisconnectDetail = detail
        // The socket is given up: a loop still reading it, and the socket itself if it is only
        // silent, would otherwise live on beside the next one.
        connectionGeneration += 1
        receiveTask?.cancel()
        if let transport {
            self.transport = nil
            await transport.close(code: 1001, reason: "reconnect")
        }
        // A close the backend makes on purpose ends the call, with nothing kept to come back to —
        // never something to reconnect past. `URLSessionVoiceSocketTransport`'s own
        // `closeDescription` is the only place the code survives once `receive()` has thrown; an
        // ordinary network drop carries none, and a missed ping (1011) is a drop like any other.
        if let detail, Self.endsCall(closeDetail: detail) {
            dependencies.log("call ended by the server detail=\(detail)")
            // Ending a call from this side never reaches here — `stopInternal` sets `isStopping`
            // first and this method returns on it — so a clean close arriving here is always one
            // the user did not ask for, and the one they are least likely to be looking at the screen
            // for. `hadUnsentText` is false because nothing here can know: a call's dictation
            // lives in the session's own draft, which this type has no view of.
            dependencies.feedback(.callEndedUnexpectedly(hadUnsentText: false))
            await stopInternal(reason: .serverClosed)
            return
        }
        // What Computer says while no socket is attached is lost on the server's side.
        if phase == "generating" || phase == "speaking" {
            turns.dropped()
            dependencies.log("call drop cut the answer phase=\(phase)")
        }
        connectionState = .reconnecting
        wasReconnecting = true
        dependencies.feedback(.connectionDropped(reason: detail))
        await scheduleReconnect(reason: detail ?? "connection lost")
    }

    private func scheduleReconnect(reason: String) async {
        guard !isStopping else { return }
        reconnectAttempt += 1
        let delaySeconds = ComputerCallReconnectPolicy.delaySeconds(forAttempt: reconnectAttempt)
        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            guard let self else { return }
            await self.dependencies.sleep(.seconds(delaySeconds))
            guard !Task.isCancelled else { return }
            await self.attemptReconnect()
        }
    }

    private func attemptReconnect() async {
        guard !isStopping, connectionState != .idle else { return }
        guard let token = dependencies.authToken(), !token.isEmpty else {
            lastStartFailure = .notAuthenticated
            return
        }
        guard let url = try? dependencies.socketURL() else {
            lastStartFailure = .malformedBackendURL
            return
        }
        await connect(url: url, token: token)
    }

    /// Forces a reconnect right now — the watchdog's own remedy for a socket that stopped
    /// carrying anything without ever throwing.
    /// Whether a close description (`close <code>[: reason]`) is one the server makes to end the
    /// bus: 1000, 1013, 1012 (a server going down) and every 4xxx (refusals, a revoked sign-in).
    /// Every other close, 1011 (a missed ping) and 1006 (a dead socket) included, is a drop.
    static func endsCall(closeDetail detail: String) -> Bool {
        let prefix = "close "
        guard detail.hasPrefix(prefix) else { return false }
        let digits = detail.dropFirst(prefix.count).prefix { $0.isNumber }
        guard let code = Int(digits) else { return false }
        return [1000, 1012, 1013].contains(code) || (4000...4999).contains(code)
    }

    private func startWatchdog() {
        watchdogTask?.cancel()
        watchdogTask = Task { [weak self] in
            guard let self else { return }
            while true {
                await self.dependencies.sleep(.seconds(Int(Self.watchdogTimeoutSeconds)))
                guard !Task.isCancelled else { return }
                guard let lastReceiveAt = await self.lastReceiveAt else { continue }
                let elapsed = await self.dependencies.now().timeIntervalSince(lastReceiveAt)
                guard elapsed >= Self.watchdogTimeoutSeconds else { continue }
                await self.handleConnectionLost(detail: "no traffic for \(Int(elapsed))s")
                return
            }
        }
    }

    private func stopWatchdog() {
        watchdogTask?.cancel()
        watchdogTask = nil
    }

    // MARK: - Uplink audio

    /// One already-captured buffer of mono 16kHz PCM16 samples, resampled by the caller — never
    /// this type's own concern, matching `VoiceUplinkSession.ingestAudioChunk`'s contract.
    /// Dropped while not `.active`: unlike a dictation take, nothing here archives what was said
    /// during a brief drop, so there is nothing to backfill later.
    ///
    /// Withheld frames still advance the offset: `sample_offset` is the true position in the
    /// stream, so it jumps forward across a withheld stretch.
    public func sendMicChunk(pcm16le samples: [Int16]) async {
        guard !samples.isEmpty, !textTurns else { return }
        guard connectionState == .active else {
            if connectionState == .reconnecting { droppedSamples += samples.count }
            return
        }
        let offset = sampleOffset
        sampleOffset += samples.count
        guard var gate else {
            await sendAudio(offset: offset, samples: samples)
            return
        }
        let wasWithholding = gate.isWithholding
        let output = gate.push(offset: offset, samples: samples)
        self.gate = gate
        await sendGated(output, resumed: wasWithholding && !gate.isWithholding)
    }

    /// Re-measures the room after the microphone changed, and tells the backend which one it is.
    public func inputRouteChanged() async {
        gate?.reset()
        guard connectionState == .active, let transport, let device = dependencies.device() else { return }
        try? await transport.send(.device(device))
    }

    private func sendGated(_ output: SilenceGate.Output, resumed: Bool) async {
        if resumed {
            let samples = output.send.reduce(0) { $0 + $1.samples.count }
            dependencies.log("gate resume preroll_ms=\(samples * 1000 / VoiceSocketProtocol.audioUplinkHz)")
        }
        for frame in output.send {
            await sendAudio(offset: frame.offset, samples: frame.samples)
        }
        if let atSample = output.silenceAt, let transport {
            dependencies.log("gate withhold at_sample=\(atSample) mode=\(gate?.settings.mode.rawValue ?? "-")")
            try? await transport.send(.silence(atSample: atSample))
        }
    }

    private func sendAudio(offset: Int, samples: [Int16]) async {
        guard let transport else { return }
        let seq = nextSeq
        nextSeq += 1
        let frame = VoiceSocketProtocol.packUplinkAudio(seq: seq, sampleOffset: offset, pcm16le: samples)
        try? await transport.sendAudio(frame)
    }

    // MARK: - Controls

    /// One of the controls a call's own spoken grammar offers, sent as a frame instead of said
    /// out loud. Dropped while this bus is not inside a session's call mode: Computer's own
    /// engine has nothing to do with any of them, so a frame sent there would be a button that
    /// silently did nothing rather than one the screen never offered.
    public func send(command: VoiceCallCommand) async {
        guard connectionState == .active, let transport else { return }
        let applies =
            switch busOwner {
            case .call: command != .turnOpen && command != .turnClosed
            case .computer: command.appliesUnderComputer
            case .transcription, .unrecognized: false
            }
        guard applies else { return }
        try? await transport.send(.command(command))
    }

    /// His voice turn opened or closed without a send; remembered so a fresh bus or a `caps`,
    /// which both forget it on the server, hear it again.
    public func noteVoiceTurn(open: Bool) async {
        voiceTurnOpen = open
        await send(command: open ? .turnOpen : .turnClosed)
    }

    private func reopenVoiceTurnIfOpen(after reason: String) async {
        guard voiceTurnOpen, textTurns, busOwner == .computer else { return }
        dependencies.log("turn open resent after=\(reason)")
        await send(command: .turnOpen)
    }

    /// His Stop while Computer thinks or speaks: halts the reply, which ends in the list where it
    /// was cut.
    public func stopComputer() async {
        turns.stopped()
        await send(command: .stop)
    }

    // MARK: - Turn mode

    /// The screen's switch, after the server took the setting: declares the new capability now
    /// when Computer holds the bus.
    public func setMode(_ mode: ComputerCallMode) async {
        self.mode = mode
        await syncCaps()
        await openGateIfStreaming()
    }

    /// His turn, as text, from the field. Listed at once, sent now when the socket is up and
    /// again under the same id until the server answers. Returns the turn's id.
    @discardableResult
    public func submitTurn(text: String, pressedAt: Date) async -> String {
        let id = ComputerTurnRules.makeTurnId()
        voiceTurnOpen = false
        turns.sent(id: id, text: text)
        outbox.add(id: id, text: text, pressedAt: pressedAt)
        timings[id] = ComputerTurnTiming(id: id, pressedAt: pressedAt)
        if let entry = outbox.entries.last, entry.id == id {
            await sendTurnText(entry)
        }
        return id
    }

    /// Whether a turn of his is still waiting for the server's answer.
    public var hasUnconfirmedTurns: Bool { !outbox.isEmpty }

    /// Declares `text_turns` again whenever the mode or the bus owner changed what it should be.
    private func syncCaps() async {
        let wanted = ComputerTurnRules.textTurns(mode: mode, busOwner: busOwner)
        guard wanted != textTurns else { return }
        textTurns = wanted
        dependencies.log("caps text_turns=\(wanted) owner=\(busOwner.rawValue)")
        guard connectionState == .active, let transport else { return }
        try? await transport.send(.caps(textTurns: wanted))
        if wanted { await reopenVoiceTurnIfOpen(after: "caps") }
    }

    /// A session's call opens the gate once per bus; Computer reads no gate.
    private func openGateIfStreaming() async {
        guard busOwner == .call, !hasOpenedGate, connectionState == .active, let transport else { return }
        hasOpenedGate = true
        try? await transport.send(.gate(open: true, reason: "button"))
    }

    private func sendTurnText(_ entry: ComputerTurnOutbox.Entry) async {
        guard connectionState == .active, let transport else { return }
        let now = dependencies.now()
        let ago = now.timeIntervalSince(entry.pressedAt)
        outbox.noteSent(id: entry.id, at: now)
        if timings[entry.id]?.sentAt == nil { timings[entry.id]?.sentAt = now }
        dependencies.log(
            "turn send \(ComputerTurnRules.shortId(entry.id)) chars=\(entry.text.unicodeScalars.count)"
                + " ago_s=\(String(format: "%.1f", ago)) failures=\(entry.failures)")
        try? await transport.send(.turnText(id: entry.id, text: entry.text, agoS: ago))
    }

    private func handleTurnAnswer(id: String, state: VoiceTurnState, error: String?, duplicate: Bool) {
        let now = dependencies.now()
        let stateName: String =
            switch state {
            case .taken: "taken"
            case .late: "late"
            case .rejected: "rejected"
            case .failed: "failed"
            case .unrecognized(let raw): raw
            }
        dependencies.log(
            "turn answer \(ComputerTurnRules.shortId(id)) state=\(stateName) error=\(error ?? "-") duplicate=\(duplicate)"
        )
        let wasPending = outbox.entries.contains { $0.id == id }
        outbox.answered(id: id, state: state, at: now)
        if state == .taken, wasPending { timings[id]?.takenAt = now }
        guard let returned = turns.answered(id: id, state: state) else { return }
        timings[id] = nil
        let line: String =
            switch state {
            case .late: ComputerTurnRules.lateMessage
            default: "Not sent: \(Self.rejectionReason(error))."
            }
        onTurnsReturned?([returned], line)
    }

    private static func rejectionReason(_ error: String?) -> String {
        switch error {
        case "not_a_call": "the call was not with Computer"
        case "empty": "it was empty"
        case "too_long": ComputerTurnRules.tooLongMessage.lowercased()
        case "bad_id": "the phone gave it an id the server refused"
        default: "the server refused it (\(error ?? "no reason given"))"
        }
    }

    /// The first audio after a taken turn ends that turn's timing line.
    private func noteFirstAudio() {
        guard let waiting = timings.first(where: { $0.value.takenAt != nil && $0.value.firstAudioAt == nil })
        else { return }
        var finished = waiting.value
        finished.firstAudioAt = dependencies.now()
        dependencies.log(finished.logLine)
        timings[waiting.key] = nil
    }

    /// An answer that ended without audio (silent work) still logs its turn's timing.
    private func logTimingsWithoutAudio() {
        for (id, timing) in timings where timing.takenAt != nil {
            dependencies.log(timing.logLine)
            timings[id] = nil
        }
    }

    /// Sends what is due again: a `failed` answer's backoff, or no answer within
    /// `ComputerTurnRules.unansweredResendSeconds` while connected.
    private func startResendLoop() {
        resendTask?.cancel()
        resendTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.dependencies.sleep(.seconds(1))
                guard !Task.isCancelled else { return }
                await self.resendDue()
            }
        }
    }

    private func resendDue() async {
        guard connectionState == .active else { return }
        for entry in outbox.due(at: dependencies.now()) where entry.dueAt != nil {
            await sendTurnText(entry)
        }
    }

    // MARK: - Downlink playback receipt

    /// The app-side player finished actually rendering the chunk carrying `ref` — forwarded as
    /// the protocol's own `played` frame, which is what lets the backend's two-state playback
    /// tracking know this audio is genuinely audible rather than merely sent.
    public func notePlayed(ref: Int) async {
        guard let transport else { return }
        try? await transport.send(.played(ref: ref))
    }

    // MARK: - End

    public func end(reason: ComputerCallEndReason = .user) async {
        guard connectionState != .idle else { return }
        await stopInternal(reason: reason)
    }

    /// The backend closed the transport on its own (Computer said "end", or the idle timeout) —
    /// the receive loop's `catch` reports this exactly like any other connection loss, so this
    /// session cannot tell "Computer hung up" apart from "the network dropped" from the error
    /// alone. A caller that wants to distinguish them reads `phase`/`lastNotice` first.
    private func stopInternal(reason: ComputerCallEndReason) async {
        isStopping = true
        stopWatchdog()
        reconnectTask?.cancel()
        receiveTask?.cancel()
        resendTask?.cancel()
        if droppedSamples > 0 {
            dependencies.log(
                "auto drop audio_ms=\(droppedSamples * 1000 / VoiceSocketProtocol.audioUplinkHz) resumed=false")
            droppedSamples = 0
        }
        if let transport {
            if hasOpenedGate { try? await transport.send(.gate(open: false, reason: "button")) }
            try? await transport.send(.bye(reason: "stop"))
            await transport.close(code: 1000, reason: "stop")
        }
        // Nothing is sent later behind his back: every turn not confirmed goes back to the field.
        _ = outbox.drain()
        timings = [:]
        voiceTurnOpen = false
        let returned = turns.removeUnconfirmed()
        transport = nil
        lastEndReason = reason
        connectionState = .idle
        isStopping = false
        if !returned.isEmpty {
            dependencies.log("turn returned count=\(returned.count) reason=call_ended")
            onTurnsReturned?(returned, "Not sent before the call ended.")
        }
    }
}
