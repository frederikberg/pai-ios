import AVFoundation
import Foundation
import Observation
import PAIKit
import UIKit

/// Ties `PAIKit`'s `ComputerCallSession` (the tested decision core: connect/reconnect, the
/// switchboard's own state, the list of turns) to what only a real device can supply —
/// `ComputerAudioIO`'s microphone capture and speaker playback, the dictation take of turn mode,
/// permission handling, and `AVAudioSession` interruption observation. Same split as
/// `VoiceRecorderController`/`VoiceUplinkSession`, for the same reason: the session has no idea a
/// microphone exists, and this type has no idea a backend does.
///
/// One instance for the app's life, exactly like `VoiceRecorderController` and for the same
/// reason: the microphone is a single exclusive resource, and a call is a thing the user starts
/// and then stops looking at. `ComputerCallView` is a window onto this, never its owner — so
/// backing out of that screen to read a session or a note leaves the call running, which is the
/// whole point of it. What ends a call is the End control, a sign-out, or the backend closing
/// the socket; nothing about navigation does.
///
/// **Turn mode** (`computer_turn_mode` at `turn`, Computer holding the bus): his turn is an
/// ordinary live dictation take into ``ComputerTurnRules/draftKey``, and Send hands the field's
/// text to Computer. The phone runs one audio engine at a time, so ``audioOwner`` alternates
/// between the take and the call's engine; how the audio session passes between them is the
/// device's "Turn mode audio" setting (``ComputerTurnAudioHandover``). Every assumption this rests
/// on logs the line that would refute it to the voice diagnostics log.
@MainActor
@Observable
final class ComputerCallController {
    /// Which engine holds the microphone and the speaker.
    enum AudioOwner: String {
        /// Nothing runs: between two engines, while the call connects, or the call is over. Once a
        /// turn-mode call is up the call loop never leaves it here for long, because with no audio
        /// running iOS suspends the app behind the lock screen and the call dies with it.
        case none
        /// His voice turn: `VoiceRecorderController`'s take, on its own engine.
        case dictation
        /// `ComputerAudioIO` plays Computer's answer; the microphone is not forwarded.
        case callReply
        /// `ComputerAudioIO` plays and streams the microphone: Auto mode and a session's call.
        case callDuplex
    }

    private(set) var session: ComputerCallSession
    private(set) var setupFailure: String?
    /// Derived client-side from downlink audio actually rendering — what the screen says
    /// "speaking" for, from the same completion receipts `notePlayed(ref:)` already needs.
    private(set) var isSpeaking = false
    private var pendingPlaybackChunks = 0
    private(set) var audioOwner: AudioOwner = .none

    // MARK: Turn mode state

    /// Whether the microphone opens by itself after an answer; per device.
    private(set) var input: ComputerTurnInput
    /// Why his voice turn is paused, or `nil`; Speak resumes.
    private(set) var pause: ComputerTurnPause?
    /// Send was pressed while the take finishes; the turn goes once its words are in.
    private(set) var sendQueued = false
    /// One line under the field saying what became of his words, until the next action.
    private(set) var turnNotice: String?
    /// Whole seconds of the open voice turn, for the status line.
    private(set) var turnSeconds = 0
    private(set) var isSwitchingMode = false
    /// Computer's audio that arrived while it could not play: the call's engine starting, or his
    /// voice turn holding the microphone. Played in order once the call's engine runs.
    private var queuedDownlink: [(ref: Int, pcm: Data)] = []
    private var droppedDownlink = 0
    private var takeStartedAt: Date?
    private var lastAudioEndedAt: Date?
    private var listenDebounce = ComputerListenDebounce()
    private var takeWatch = ComputerTurnTakeWatch()
    /// The call's engine could not be started to keep a quiet call alive; not tried again until
    /// his next action or take, so a failing start is not retried every tick.
    private var idleEngineFailed = false
    /// An audio interruption (a phone call, Siri, the keyboard's dictation) holds the audio session
    /// in turn mode: the call stays up, its engine waits. Cleared by the interruption's end or by
    /// his next action, since iOS does not always announce the end.
    private var interruptedAt: Date?
    private var droppedWhileInterrupted = 0
    private var audioWhileListening = 0
    private var isOpeningTurn = false
    private var isStartingCallEngine = false
    /// A sent turn whose answer has not run its course: the microphone stays closed until the
    /// phase has left `listening` and come back, so it never opens under Computer thinking.
    private var awaitingAnswer = false
    private var answerStarted = false
    private var awaitingAnswerSince: Date?
    private var turnLoopTask: Task<Void, Never>?

    private let audioIO = ComputerAudioIO()
    private let feedbackNotifier: VoiceFeedbackNotifier
    private let toasts: ToastCenter
    private let voice: VoiceRecorderController
    private let drafts: DraftStore
    private let settingsStore: SettingsStore
    private let audioSession = AVAudioSession.sharedInstance()
    /// `nonisolated(unsafe)` so `deinit` — which is nonisolated — can unregister it, same
    /// discipline as `VoiceRecorderController.interruptionObserver`: written once on the main
    /// actor during setup and read once at deallocation, when nothing else holds a reference, so
    /// there is no concurrent access for the isolation to protect.
    private nonisolated(unsafe) var interruptionObserver: NSObjectProtocol?
    /// One ordered consumer for every captured chunk, not one unstructured `Task` per chunk —
    /// exactly `VoiceRecorderController.wireCaptureCallbacks`'s own reasoning: two chunks each
    /// spawned as their own `Task` can resume out of order across `sendMicChunk`'s own `await`,
    /// corrupting the sample offset the backend uses to place this take's audio. Feeding a stream
    /// synchronously from `onMicChunk` and draining it from one long-running task is what actually
    /// guarantees order, rather than merely hoping the scheduler preserves it.
    private var micChunkContinuation: AsyncStream<[Int16]>.Continuation?
    /// Same `nonisolated(unsafe)` discipline as `interruptionObserver` — `deinit` only ever calls
    /// `cancel()` on whatever this held, never anything that touches this actor's isolated state.
    private nonisolated(unsafe) var micChunkConsumerTask: Task<Void, Never>?

    private static let heartbeatSeconds: TimeInterval = 15
    /// How long a taken turn waits for the phase to leave `listening` before the microphone may
    /// open anyway — a server that never announces its thinking must not keep him mute.
    private static let answerPhaseGraceSeconds: TimeInterval = 10
    private static let loopTick: Duration = .milliseconds(100)
    /// The reason `startCallEngine` gets when it starts only to keep a quiet call alive.
    private static let idleReason = "idle"

    private var draftKey: String { ComputerTurnRules.draftKey }

    init(
        requestFactory: PaiRequestFactory, authToken: @escaping @Sendable () -> String?, settingsStore: SettingsStore,
        voice: VoiceRecorderController, drafts: DraftStore, toasts: ToastCenter
    ) {
        self.toasts = toasts
        self.voice = voice
        self.drafts = drafts
        self.settingsStore = settingsStore
        input =
            UserDefaults.standard.string(forKey: ComputerTurnRules.inputDefaultsKey)
            .flatMap(ComputerTurnInput.init(rawValue:)) ?? .voice
        // Its own notifier over its own audio engine, not `VoiceRecorderController`'s: only one
        // of the two engines is ever running, and a cue rendered through the idle one is a cue
        // nobody hears. The `FeedbackPolicy` inside is what keeps a bad patch of signal to a
        // handful of sounds rather than one per flap.
        let notifier = VoiceFeedbackNotifier(earcons: EarconPlayer(audioIO: audioIO))
        feedbackNotifier = notifier
        session = ComputerCallSession(
            dependencies: ComputerCallDependencies(
                makeTransport: { URLSessionVoiceSocketTransport() },
                socketURL: { try requestFactory.voiceSocketURL() },
                authToken: authToken,
                feedback: { event in MainActor.assumeIsolated { notifier.handle(event) } },
                silenceGate: { MainActor.assumeIsolated { settingsStore.silenceGate } },
                device: { MainActor.assumeIsolated { VoiceDevice.current() } },
                log: { line in AppVoiceDiagnosticsLog.shared.log(.info, .gate, line) }
            ))

        let (chunkStream, continuation) = AsyncStream<[Int16]>.makeStream()
        micChunkContinuation = continuation
        micChunkConsumerTask = Task { [weak self] in
            for await samples in chunkStream {
                // Only a streaming call forwards the microphone; while the call's engine only
                // plays an answer, what it captures goes nowhere.
                guard let self, self.audioOwner == .callDuplex else { continue }
                await self.session.sendMicChunk(pcm16le: samples)
            }
        }
        audioIO.onMicChunk = { samples in
            continuation.yield(samples)
        }
        audioIO.onConfigurationChange = { [weak self] in
            Task { @MainActor [weak self] in self?.handleConfigurationChange() }
        }
        session.onAudioDown = { [weak self] ref, pcm in
            Task { @MainActor [weak self] in self?.receiveAudio(ref: ref, pcm: pcm) }
        }
        session.onClearRequested = { [weak self] in
            Task { @MainActor [weak self] in self?.handleClearRequested() }
        }
        session.onTurnsReturned = { [weak self] texts, line in
            self?.returnToField(texts, line: line)
        }
        session.onNotice = { [weak self] code, text in
            self?.handleNotice(code: code, text: text)
        }

        observeInterruptions()
    }

    deinit {
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
        }
        micChunkConsumerTask?.cancel()
    }

    // MARK: - Mode

    private var registry: SettingsRegistryStore { settingsStore.registry }

    /// The mode the screen's switch shows: the running call's, otherwise the person's setting as
    /// this phone last read or wrote it.
    var mode: ComputerCallMode {
        isLive ? session.mode : storedMode
    }

    private var storedMode: ComputerCallMode {
        ComputerTurnRules.mode(setting: registry.person[ComputerTurnRules.modeKey]?.stringValue)
    }

    /// Whether this call takes his turns as text right now: turn mode with Computer holding the bus.
    var isTurnMode: Bool { isLive && session.textTurns }

    private var handover: ComputerTurnAudioHandover {
        UserDefaults.standard.string(forKey: ComputerTurnRules.handoverDefaultsKey)
            .flatMap(ComputerTurnAudioHandover.init(rawValue:)) ?? .hold
    }

    /// The screen's `Auto | Turn` switch. Writes the person's setting first; only once the server
    /// took it does a running call change, and a refusal leaves everything as it was.
    func setMode(_ target: ComputerCallMode) async {
        guard !isSwitchingMode, target != mode else { return }
        isSwitchingMode = true
        defer { isSwitchingMode = false }
        let saved = await registry.update(ComputerTurnRules.modeKey, to: .string(target.rawValue))
        log("turn mode switch to=\(target.rawValue) saved=\(saved) live=\(isLive)")
        guard saved else {
            turnNotice = "Couldn't switch: \(registry.errorMessage ?? "the server refused the setting")."
            return
        }
        guard isLive else { return }
        // A pause belongs to the turn it stopped; a switch starts afresh in the new mode.
        pause = nil
        clearInterruption(by: "mode")
        switch target {
        case .auto:
            sendQueued = false
            if voice.isRecording(draftKey: draftKey) {
                await stopTake(reason: "auto", keepSessionActive: true)
                await session.noteVoiceTurn(open: false)
            }
            await session.setMode(.auto)
            if !VoiceRecordingResult.withoutSttMarkers(fieldText).isEmpty {
                turnNotice = ComputerTurnRules.keptForTurnModeMessage
            }
            await startCallEngine(forwardingMic: true, reason: "auto")
        case .turn:
            if audioOwner == .callDuplex { audioOwner = .callReply }
            await session.setMode(.turn)
            turnNotice = nil
        }
    }

    // MARK: - Start and end

    /// `connectSession` connects straight into that PAI session's call mode rather than
    /// reaching Computer first — what the launcher's call tiles and a composer's own
    /// "Call this session" ask for.
    func start(connectSession: String? = nil) async {
        setupFailure = nil
        turnNotice = nil
        pause = nil
        sendQueued = false
        awaitingAnswer = false
        idleEngineFailed = false
        interruptedAt = nil
        queuedDownlink = []
        // One episode per call, so a drop announced during the last one cannot be updated in
        // place by this one — and so the per-cause dedup starts clean.
        feedbackNotifier.beginTake(id: "call-\(Int(Date().timeIntervalSince1970 * 1000))", subject: .call)
        guard await requestMicrophonePermission() else {
            setupFailure = "Microphone access is off — enable it in Settings to talk to Computer."
            return
        }
        // Read fresh: the mode may have been switched on another device since this phone last
        // read its settings. A failed read keeps the value this phone last had.
        await registry.load()
        let setting = registry.person[ComputerTurnRules.modeKey]?.stringValue
        let mode = ComputerTurnRules.mode(setting: setting)
        let textTurns = ComputerTurnRules.textTurns(mode: mode, busOwner: connectSession == nil ? .computer : .call)
        log(
            "turn call start mode=\(mode.rawValue) setting=\(setting ?? "-") read=\(registry.loadError == nil ? "fresh" : "cached")"
                + " text_turns=\(textTurns) handover=\(handover.rawValue)")
        if !textTurns {
            do {
                try await audioIO.start()
                audioOwner = .callDuplex
            } catch {
                setupFailure = "Couldn't start the microphone. Try again."
                return
            }
        }
        await session.start(connectSession: connectSession, mode: mode)
        if let failure = session.lastStartFailure {
            setupFailure = failure.userMessage
            audioIO.stop()
            audioOwner = .none
            return
        }
        turnLoopTask?.cancel()
        turnLoopTask = Task { [weak self] in await self?.runCallLoop() }
    }

    /// Whether a call is running right now — what the app-wide call bar and every door onto the
    /// voice screen read, so none of them re-derives it from a different field.
    var isLive: Bool { session.connectionState != .idle }

    func end() async {
        turnLoopTask?.cancel()
        turnLoopTask = nil
        sendQueued = false
        // The session first, so End ends the call at once; turns it never confirmed go back to
        // the field from inside it.
        await session.end()
        releaseAudio(reason: "end")
    }

    /// Everything a call held, once it is over by anyone's hand: a running take finishes the
    /// ordinary way (its words stay in the field for the next call), the call's engine stops.
    ///
    /// The chunk stream is deliberately NOT finished here: this controller outlives any one
    /// call, and a finished `AsyncStream` cannot be reopened — the next call would capture
    /// audio into a consumer that had already returned, with nothing anywhere saying so.
    private func releaseAudio(reason: String) {
        audioIO.stop()
        audioOwner = .none
        interruptedAt = nil
        pendingPlaybackChunks = 0
        isSpeaking = false
        queuedDownlink = []
        // Not waited for: the take's own stop waits for its receipt, and ending a call must not.
        if voice.isRecording(draftKey: draftKey) {
            Task { await self.stopTake(reason: reason, keepSessionActive: false) }
        }
    }

    /// Sends one of the controls the call's own spoken grammar also offers
    /// (`docs/VOICE_PROTOCOL.md`'s `command` frame). The session drops a kind the engine holding
    /// the bus does not act on.
    func send(command: VoiceCallCommand) async {
        await session.send(command: command)
    }

    // MARK: - Turn mode: his actions

    var fieldText: String { drafts.draft(for: draftKey).text }

    /// Send: the field's words go to Computer as his turn. A take still recording is stopped the
    /// ordinary way first and the turn goes once its words are in; a second press meanwhile
    /// cancels the queued send.
    func sendTurn() async {
        let pressedAt = Date()
        if sendQueued {
            sendQueued = false
            log("turn send cancelled while words arrive")
            return
        }
        turnNotice = nil
        if voice.isRecording(draftKey: draftKey) {
            sendQueued = true
            await stopTake(reason: "send", keepSessionActive: handover == .hold)
            guard sendQueued else {
                await session.noteVoiceTurn(open: false)
                pause = .stopped
                turnNotice = "Send cancelled — your words are in the field, nothing was sent."
                return
            }
            sendQueued = false
        }
        switch ComputerTurnRules.sendCheck(field: fieldText) {
        case .empty:
            await session.noteVoiceTurn(open: false)
            turnNotice = ComputerTurnRules.nothingToSendMessage
        case .tooLong:
            await session.noteVoiceTurn(open: false)
            pause = .stopped
            turnNotice = ComputerTurnRules.tooLongMessage
        case .send(let text):
            drafts.clearAfterSend(key: draftKey)
            awaitingAnswer = true
            answerStarted = false
            awaitingAnswerSince = nil
            let stopMs = Int(Date().timeIntervalSince(pressedAt) * 1000)
            log("turn press words_ready_ms=\(stopMs) chars=\(text.unicodeScalars.count)")
            await session.submitTurn(text: text, pressedAt: pressedAt)
            clearInterruption(by: "send")
            // Started at the press, so the audio session stays active while Computer thinks and
            // iOS does not suspend the app in a pocket.
            await startCallEngine(forwardingMic: false, reason: "send")
        }
    }

    /// Type: the keyboard takes the turn; the take stops the ordinary way and its words stay.
    func switchToTyping() async {
        setInput(.type)
        turnNotice = nil
        clearInterruption(by: "type")
        guard voice.isRecording(draftKey: draftKey), !sendQueued else { return }
        await stopTake(reason: "type", keepSessionActive: handover == .hold)
        await session.noteVoiceTurn(open: false)
    }

    /// Speak: the microphone opens at the end of the field once Computer is quiet.
    func switchToSpeaking() {
        setInput(.voice)
        pause = nil
        turnNotice = nil
        clearInterruption(by: "speak")
        listenDebounce.reset()
    }

    /// Stop while Computer thinks or speaks: the reply halts here at once and on the server.
    func stopComputer() async {
        dropLocalPlayback()
        await session.stopComputer()
        log("turn stop pressed phase=\(session.phase)")
    }

    func editField(_ text: String) {
        drafts.setDraftText(key: draftKey, text: text)
    }

    private func setInput(_ value: ComputerTurnInput) {
        input = value
        UserDefaults.standard.set(value.rawValue, forKey: ComputerTurnRules.inputDefaultsKey)
    }

    private func returnToField(_ texts: [String], line: String) {
        drafts.setDraftText(key: draftKey, text: ComputerTurnRules.field(returning: texts, to: fieldText))
        awaitingAnswer = false
        guard isLive else {
            // The call is over and its screen may be gone with it: say so where it is seen.
            toasts.show("\(line) Your words wait in Computer's field for the next call.")
            return
        }
        turnNotice = line
        pause = .stopped
    }

    /// A turn Computer found no words in is answered by this notice and nothing else: no `heard`,
    /// no phase change. The answer wait ends here rather than after its ten-second fallback.
    private func handleNotice(code: String, text: String) {
        guard code == VoiceNoticeCode.heardNothing, session.textTurns else { return }
        log("turn heard nothing awaiting_answer=\(awaitingAnswer)")
        awaitingAnswer = false
        turnNotice = text
    }

    // MARK: - Turn mode: the loop

    /// Runs while a call is live: hands the audio between the engines as the mode, the phase and
    /// his input ask, pauses a silent turn, and logs the heartbeat that shows the call alive in a
    /// pocket. On its way out (the call ended by anyone) it releases what the call held.
    private func runCallLoop() async {
        var lastHeartbeat = Date.distantPast
        while !Task.isCancelled, session.connectionState != .idle {
            let now = Date()
            if now.timeIntervalSince(lastHeartbeat) >= Self.heartbeatSeconds {
                lastHeartbeat = now
                log(
                    "turn alive phase=\(session.phase) owner=\(audioOwner.rawValue)"
                        + " background=\(UIApplication.shared.applicationState != .active)"
                        + " text_turns=\(session.textTurns) state=\(session.connectionState)"
                        + " interrupted=\(interruptedAt != nil)")
            }
            if session.textTurns {
                await stepTurnMode(now: now)
            } else {
                await stepStreaming()
            }
            try? await Task.sleep(for: Self.loopTick)
        }
        guard !Task.isCancelled else { return }
        releaseAudio(reason: "call_ended")
    }

    /// Auto mode, or a session's call: the call's engine streams the microphone, as always.
    private func stepStreaming() async {
        switch audioOwner {
        case .callDuplex: return
        case .callReply: audioOwner = .callDuplex
        case .dictation:
            await stopTake(reason: "streaming", keepSessionActive: true)
            await session.noteVoiceTurn(open: false)
            await startCallEngine(forwardingMic: true, reason: "streaming")
        case .none:
            await startCallEngine(forwardingMic: true, reason: "streaming")
        }
    }

    private func stepTurnMode(now: Date) async {
        if audioOwner == .callDuplex { audioOwner = .callReply }

        if audioOwner == .dictation {
            if let takeStartedAt { turnSeconds = Int(now.timeIntervalSince(takeStartedAt)) }
            let recording = voice.isRecording(draftKey: draftKey)
            switch takeWatch.observe(recording: recording, sendQueued: sendQueued, text: fieldText, at: now) {
            case .keep:
                break
            case .pause:
                await pauseTurn()
                return
            case .endedOnItsOwn:
                // An interruption or a dead microphone: his turn is closed, his words stay.
                log(
                    "turn take ended on its own state=\(voice.state) failure=\(voice.setupFailure.map { "\($0)" } ?? "-")"
                )
                audioOwner = .none
                takeStartedAt = nil
                await session.noteVoiceTurn(open: false)
                pause = .stopped
                turnNotice = ComputerTurnRules.microphoneStoppedMessage
            }
        }

        if awaitingAnswer {
            if session.phase != "listening" { answerStarted = true }
            if answerStarted, session.phase == "listening" {
                awaitingAnswer = false
            } else if !answerStarted, !session.hasUnconfirmedTurns {
                let since = awaitingAnswerSince ?? now
                awaitingAnswerSince = since
                if now.timeIntervalSince(since) >= Self.answerPhaseGraceSeconds {
                    log("turn answer wait released reason=no_phase_change")
                    awaitingAnswer = false
                }
            }
        }

        let quiet =
            session.connectionState == .active && session.phase == "listening" && pendingPlaybackChunks == 0
            && queuedDownlink.isEmpty && !session.hasUnconfirmedTurns && !awaitingAnswer
        let wantsVoice =
            input == .voice && pause == nil && !sendQueued && audioOwner != .dictation && !isOpeningTurn
            && voice.state == .idle && interruptedAt == nil
        if listenDebounce.update(quiet: quiet && wantsVoice, at: now) {
            listenDebounce.reset()
            await openVoiceTurn()
            return
        }
        // Typing, paused, or waiting: the call's engine keeps running, its microphone not
        // forwarded, so the app keeps running behind the lock screen and Computer's next words
        // play at once. Not while a take is about to open, and not before the call is up.
        if audioOwner == .none, !(quiet && wantsVoice), session.connectionState != .connecting, !idleEngineFailed,
            !isStartingCallEngine, !isOpeningTurn, interruptedAt == nil
        {
            await startCallEngine(forwardingMic: false, reason: Self.idleReason)
            if audioOwner == .none { idleEngineFailed = true }
        }
    }

    /// Step 1 of a turn: the call's engine gives the microphone up and a live take starts into
    /// the field, after whatever it already holds.
    private func openVoiceTurn() async {
        isOpeningTurn = true
        defer { isOpeningTurn = false }
        let begun = Date()
        let sinceAnswerMs = lastAudioEndedAt.map { Int(begun.timeIntervalSince($0) * 1000) }
        if audioOwner == .callReply || audioOwner == .callDuplex {
            audioIO.stop(deactivatingSession: handover == .release)
            audioOwner = .none
        }
        await voice.start(draftKey: draftKey, preText: fieldText, sttMode: .live)
        let ok = voice.isRecording(draftKey: draftKey) && voice.isCapturing
        let ms = Int(Date().timeIntervalSince(begun) * 1000)
        log(
            "turn take start ok=\(ok) ms=\(ms) handover=\(handover.rawValue)"
                + " failure=\(voice.setupFailure.map { "\($0)" } ?? "-")")
        guard ok else {
            pause = .stopped
            turnNotice =
                voice.setupFailure?.userMessage ?? "Couldn't start the microphone — type your turn or tap Speak."
            return
        }
        log("turn swap to=listen ms=\(ms) since_answer_ms=\(sinceAnswerMs.map(String.init) ?? "-")")
        audioOwner = .dictation
        idleEngineFailed = false
        takeStartedAt = Date()
        turnSeconds = 0
        audioWhileListening = 0
        takeWatch.opened(text: fieldText, at: Date())
        await session.noteVoiceTurn(open: true)
    }

    /// Three minutes without a new word: the take stops the ordinary way, the words stay, and
    /// the call waits with the call's engine running until he speaks or types.
    private func pauseTurn() async {
        log("turn paused after_s=\(Int(ComputerTurnRules.pauseSeconds))")
        await stopTake(reason: "pause", keepSessionActive: handover == .hold)
        await session.noteVoiceTurn(open: false)
        pause = .afterSilence
    }

    /// Stops his take the ordinary way and waits until its words are in the field.
    private func stopTake(reason: String, keepSessionActive: Bool) async {
        let begun = Date()
        takeWatch.stopping()
        defer { takeWatch.stopped() }
        await voice.stop(keepingAudioSessionActive: keepSessionActive)
        // A stop already under way (another caller's) returns at once; the words are only in
        // once the take is no longer this field's.
        var waited = 0
        while voice.isRecording(draftKey: draftKey), waited < 700 {
            try? await Task.sleep(for: .milliseconds(50))
            waited += 1
        }
        takeStartedAt = nil
        if audioWhileListening > 0 { log("audio while listening n=\(audioWhileListening)") }
        audioWhileListening = 0
        if audioOwner == .dictation { audioOwner = .none }
        log(
            "turn take stop reason=\(reason) ms=\(Int(Date().timeIntervalSince(begun) * 1000))"
                + " keep_session=\(keepSessionActive)")
    }

    // MARK: - Audio

    /// Brings the call's engine up for an answer (`forwardingMic: false`) or a streaming call.
    /// Audio that waited for it plays first, in order.
    private func startCallEngine(forwardingMic: Bool, reason: String) async {
        let owner: AudioOwner = forwardingMic ? .callDuplex : .callReply
        if audioIO.isRunning {
            audioOwner = owner
            flushQueuedDownlink()
            return
        }
        guard !isStartingCallEngine else { return }
        isStartingCallEngine = true
        defer { isStartingCallEngine = false }
        if voice.isRecording(draftKey: draftKey) {
            await stopTake(reason: reason, keepSessionActive: handover == .hold)
        }
        let begun = Date()
        droppedDownlink = 0
        do {
            try await audioIO.start()
        } catch {
            droppedDownlink += queuedDownlink.count
            queuedDownlink = []
            log(
                "turn swap to=reply failed error=\(error) dropped=\(droppedDownlink) handover=\(handover.rawValue)"
                    + " reason=\(reason) background=\(UIApplication.shared.applicationState != .active)")
            if reason != Self.idleReason { toasts.show("Couldn't start the speaker for Computer's answer.") }
            return
        }
        audioOwner = owner
        let queued = queuedDownlink.count
        flushQueuedDownlink()
        log(
            "turn swap to=\(forwardingMic ? "stream" : "reply") ms=\(Int(Date().timeIntervalSince(begun) * 1000))"
                + " queued=\(queued) dropped=\(droppedDownlink) handover=\(handover.rawValue) reason=\(reason)")
    }

    /// A chunk of Computer's speech. Plays now when the call's engine runs; otherwise waits for
    /// it — started at once when nothing holds the microphone, after his turn when it does.
    private func receiveAudio(ref: Int, pcm: Data) {
        if audioOwner == .dictation {
            audioWhileListening += 1
            if audioWhileListening == 1 { log("audio while listening n=1 phase=\(session.phase)") }
        }
        guard (audioOwner == .callReply || audioOwner == .callDuplex), audioIO.isRunning, !isStartingCallEngine else {
            // Nothing can play until the interruption ends, which may be minutes away; the words
            // are in the list as text.
            if interruptedAt != nil, audioOwner != .dictation {
                droppedWhileInterrupted += 1
                return
            }
            queuedDownlink.append((ref, pcm))
            if audioOwner == .none, session.textTurns {
                Task { await startCallEngine(forwardingMic: false, reason: "audio") }
            }
            return
        }
        schedule(ref: ref, pcm: pcm)
    }

    private func flushQueuedDownlink() {
        let waiting = queuedDownlink
        queuedDownlink = []
        for chunk in waiting { schedule(ref: chunk.ref, pcm: chunk.pcm) }
    }

    private func schedule(ref: Int, pcm: Data) {
        pendingPlaybackChunks += 1
        isSpeaking = true
        let scheduled = audioIO.play(pcm16le: pcm) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                pendingPlaybackChunks = max(0, pendingPlaybackChunks - 1)
                if pendingPlaybackChunks == 0 {
                    isSpeaking = false
                    lastAudioEndedAt = Date()
                }
                await session.notePlayed(ref: ref)
            }
        }
        guard !scheduled else { return }
        // Never played, so never reported as played.
        droppedDownlink += 1
        pendingPlaybackChunks = max(0, pendingPlaybackChunks - 1)
        if pendingPlaybackChunks == 0 { isSpeaking = false }
        log("turn audio not scheduled ref=\(ref) owner=\(audioOwner.rawValue)")
    }

    /// A barge-in: whatever was queued for playback is gone the instant this arrives
    /// (`docs/VOICE_PROTOCOL.md`'s `clear`), so nothing left playing means nothing left to call
    /// `isSpeaking` for either — the completion handlers those cleared buffers would have fired
    /// never will, since `AVAudioPlayerNode.stop()` drops them outright.
    private func handleClearRequested() {
        dropLocalPlayback()
    }

    private func dropLocalPlayback() {
        if audioIO.isRunning { audioIO.clearPlayback() }
        queuedDownlink = []
        pendingPlaybackChunks = 0
        isSpeaking = false
        lastAudioEndedAt = Date()
    }

    /// The engine invalidated every tap and connection on itself — a route change (a Bluetooth
    /// headset switching profile, above all), matching `MicrophoneCapture.onConfigurationChange`'s
    /// own doc comment. `restart()` rebuilds the graph against the new input without deactivating
    /// the session or leaving the old player node attached. Speech scheduled but not yet played
    /// went with the old graph and its completion handlers never fire, so the playback
    /// bookkeeping is reset the way a barge-in resets it; the next downlink chunk plays on the
    /// rebuilt node. Ends the call rather than leaving it half-broken if the rebuild fails.
    ///
    /// Only while the call's own engine holds the audio: restarting it under his running take
    /// would start a second engine.
    private func handleConfigurationChange() {
        guard session.connectionState != .idle, audioOwner == .callReply || audioOwner == .callDuplex else {
            log("call engine configuration change ignored owner=\(audioOwner.rawValue)")
            return
        }
        do {
            try audioIO.restart()
            pendingPlaybackChunks = 0
            isSpeaking = false
            Task { await session.inputRouteChanged() }
        } catch {
            toasts.show("Lost the microphone — ending the call with Computer.")
            Task { await end() }
        }
    }

    private func requestMicrophonePermission() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return true
        case .denied: return false
        case .undetermined:
            return await withCheckedContinuation { continuation in
                AVAudioApplication.requestRecordPermission { granted in
                    continuation.resume(returning: granted)
                }
            }
        @unknown default: return false
        }
    }

    /// The system took the audio session (a phone call, Siri, the keyboard's own dictation): the
    /// engine running on it has already stopped when `.began` arrives.
    ///
    /// A streaming call (Auto, a session's call) ends: its microphone is the whole of his side, and
    /// the screen has no state that would show it deaf. A turn-mode call stays up, because the
    /// socket and his field need no audio: the call's engine stops and starts again at `.ended`,
    /// and his running take pauses and resumes itself (`VoiceRecorderController`). Which of the two
    /// is decided by `textTurns`, not by `audioOwner`: the call's engine holds the audio in both.
    private func observeInterruptions() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: audioSession, queue: .main
        ) { [weak self] notification in
            guard
                let typeValue = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                let type = AVAudioSession.InterruptionType(rawValue: typeValue)
            else { return }
            let optionsValue = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
            let shouldResume =
                optionsValue.map { AVAudioSession.InterruptionOptions(rawValue: $0).contains(.shouldResume) } ?? false
            let reason = notification.userInfo?[AVAudioSessionInterruptionReasonKey] as? UInt
            Task { @MainActor [weak self] in
                guard let self, self.isLive else { return }
                switch type {
                case .began:
                    await self.interruptionBegan(reason: reason)
                case .ended:
                    self.interruptionEnded(shouldResume: shouldResume)
                @unknown default:
                    break
                }
            }
        }
    }

    private func interruptionBegan(reason: UInt?) async {
        log(
            "call interrupted owner=\(audioOwner.rawValue) text_turns=\(session.textTurns) input=\(input.rawValue)"
                + " phase=\(session.phase) reason=\(reason.map(String.init) ?? "-")"
                + " background=\(UIApplication.shared.applicationState != .active)")
        guard session.textTurns else {
            toasts.show("Computer ended — something else needed the microphone.")
            await end()
            return
        }
        interruptedAt = Date()
        droppedWhileInterrupted = 0
        if audioOwner == .callReply || audioOwner == .callDuplex {
            audioIO.stop(deactivatingSession: false)
            audioOwner = .none
        }
        // Buffers on the stopped engine never report played; left counted, they would keep the
        // microphone from ever opening again.
        dropLocalPlayback()
        // The microphone would otherwise be said to listen while it cannot.
        if input == .voice, pause == nil, audioOwner != .dictation {
            pause = .stopped
            turnNotice = ComputerTurnRules.interruptedMessage
        }
    }

    /// `shouldResume` false means another app now holds the audio on purpose: the call's engine
    /// waits for his next action rather than taking the audio back.
    private func interruptionEnded(shouldResume: Bool) {
        guard let since = interruptedAt else {
            log("call interruption ended should_resume=\(shouldResume) owner=\(audioOwner.rawValue)")
            return
        }
        log(
            "call interruption ended should_resume=\(shouldResume) after_ms=\(Int(Date().timeIntervalSince(since) * 1000))"
                + " owner=\(audioOwner.rawValue) dropped=\(droppedWhileInterrupted)")
        guard shouldResume else {
            turnNotice = ComputerTurnRules.interruptedMessage
            return
        }
        clearInterruption(by: "ended")
        // Only the pause this interruption made, recognised by its line; one his own action or a
        // returned turn made since stays.
        if pause == .stopped, turnNotice == ComputerTurnRules.interruptedMessage {
            pause = nil
            turnNotice = nil
        }
    }

    /// The call may run audio again: at the interruption's end or his next action. A clear `by` an
    /// action means iOS never announced the end.
    private func clearInterruption(by cause: String) {
        idleEngineFailed = false
        guard let since = interruptedAt else { return }
        interruptedAt = nil
        if cause != "ended" {
            log("call interruption cleared by=\(cause) after_ms=\(Int(Date().timeIntervalSince(since) * 1000))")
        }
    }

    private func log(_ line: String) {
        AppVoiceDiagnosticsLog.shared.log(.info, .mode, line)
    }
}

// MARK: - The screen

extension ComputerCallController {
    /// The turn-mode status line and controls, derived once from what the call and the take report.
    var turnScreen: ComputerTurnScreen {
        let take: ComputerTurnScreen.Take
        if voice.isRecording(draftKey: draftKey) {
            take = voice.state == .stopping ? .finishing : .recording(seconds: turnSeconds)
        } else {
            take = .none
        }
        return ComputerTurnScreen.make(
            ComputerTurnScreen.Inputs(
                connection: session.connectionState, phase: session.phase,
                computerAudible: isSpeaking || !queuedDownlink.isEmpty, take: take, sendQueued: sendQueued,
                paused: pause, input: input, fieldText: fieldText))
    }
}
