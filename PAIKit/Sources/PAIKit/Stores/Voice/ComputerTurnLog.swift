import Foundation

/// How a call with Computer takes his turns. `turn` is the person setting `computer_turn_preset`
/// at `explicit`: he dictates or types each turn and sends it; every other value is `auto`, the
/// streaming call where Computer decides when he has finished.
public enum ComputerCallMode: String, Sendable, Equatable {
    case auto, turn
}

/// Whether the microphone opens by itself after an answer in turn mode (`voice`) or the field
/// waits for the keyboard (`type`). Per device.
public enum ComputerTurnInput: String, Sendable, Equatable {
    case voice, type
}

/// How the phone hands its one audio engine between his dictation and Computer's answer. Only a
/// device shows which keeps a Bluetooth headset on one profile, keeps the speaker route and
/// survives the locked phone, so both ship behind a switch.
public enum ComputerTurnAudioHandover: String, Sendable, Equatable, CaseIterable {
    /// The audio session stays active across the hand-over; the next engine starts on it.
    case hold
    /// Each engine activates and deactivates the session for itself.
    case release
}

/// The values and rules of turn mode that both clients share (`docs/VOICE_PROTOCOL.md`).
public enum ComputerTurnRules {
    public static let presetKey = "computer_turn_preset"
    /// The one value of `computer_turn_preset` that means turn mode.
    public static let turnPreset = "explicit"
    /// The device-only draft his voice turn dictates into and his typed turn is written in.
    public static let draftKey = DraftKey.local("computer-turn")
    /// The longest turn the server takes, counted in Unicode scalars as the server counts.
    public static let maxChars = 20_000
    /// A voice turn whose words did not change for this long is paused.
    public static let pauseSeconds: TimeInterval = 180
    /// How long Computer must be quiet, with nothing queued or playing, before the microphone opens.
    public static let listenDebounceSeconds: TimeInterval = 0.4
    /// A `turn_text` with no `turn` answer this long after it left is sent again.
    public static let unansweredResendSeconds: TimeInterval = 5

    public static let tooLongMessage = "Too long for one turn (20 000 characters)"
    public static let nothingToSendMessage = "Nothing to send"
    public static let lateMessage = "Not sent: it waited more than two minutes. Send it again if it still applies."
    public static let pausedMessage = "Paused after 3 minutes without a word"
    public static let keptForTurnModeMessage = "Your unsent words are kept for turn mode"
    public static let sessionFaceCaption = "Inside a session the call is hands-free"

    /// UserDefaults keys of the per-device values.
    public static let autoPresetDefaultsKey = "computerAutoPreset"
    public static let inputDefaultsKey = "computerTurnInput"
    public static let handoverDefaultsKey = "computerTurnAudioHandover"

    public static func mode(preset: String?) -> ComputerCallMode {
        preset == turnPreset ? .turn : .auto
    }

    /// What the Computer socket declares: turn mode, and Computer holds the bus. Inside a
    /// session's call the phone streams as it always has.
    public static func textTurns(mode: ComputerCallMode, busOwner: VoiceBusOwner) -> Bool {
        mode == .turn && busOwner == .computer
    }

    public enum SendCheck: Equatable, Sendable {
        case empty
        case tooLong
        case send(String)
    }

    /// What Send would hand to Computer: the field without dictation markers, trimmed.
    public static func sendCheck(field: String) -> SendCheck {
        let text = VoiceRecordingResult.withoutSttMarkers(field)
        if text.isEmpty { return .empty }
        if text.unicodeScalars.count > maxChars { return .tooLong }
        return .send(text)
    }

    /// The field once turns that were not sent come back: their texts in the order given, each on
    /// its own line, ahead of what the field holds.
    public static func field(returning texts: [String], to field: String) -> String {
        let parts = texts.filter { !$0.isEmpty } + (field.isEmpty ? [] : [field])
        return parts.joined(separator: "\n")
    }

    /// Seconds before the next send of a turn the server answered `failed` for the `failures`th
    /// time in a row: 2, 5, 10, then every 10.
    public static func retryDelay(afterFailures failures: Int) -> TimeInterval {
        switch failures {
        case ...1: 2
        case 2: 5
        default: 10
        }
    }

    /// A turn's own id: unique for good, of the alphabet the server accepts.
    public static func makeTurnId() -> String {
        UUID().uuidString.lowercased()
    }

    /// The first eight characters of a turn id, for log lines.
    public static func shortId(_ id: String) -> String {
        String(id.prefix(8))
    }
}

// MARK: - The list of turns

/// One row of the call's list: his turn, Computer's answer, or a note between them.
public struct ComputerTurnRow: Identifiable, Equatable, Sendable {
    public enum Who: Equatable, Sendable {
        case you, computer, note
    }

    public enum Phase: Equatable, Sendable {
        /// His, handed to the socket and not yet confirmed.
        case sending
        /// His, taken by Computer (or seen in Auto mode).
        case sent
        /// Computer's, still arriving.
        case speaking
        case done
        /// Computer's, cut by a barge-in or his Stop.
        case stopped
        /// A note row.
        case note
    }

    public let id: String
    public let who: Who
    public internal(set) var text: String
    public internal(set) var state: Phase
    /// His row: Computer has reported this turn as heard.
    public internal(set) var heard: Bool
    /// Computer's row: the sentence last appended, for dropping a repeat.
    var lastSentence: String?

    init(id: String, who: Who, text: String, state: Phase, heard: Bool = false, lastSentence: String? = nil) {
        self.id = id
        self.who = who
        self.text = text
        self.state = state
        self.heard = heard
        self.lastSentence = lastSentence
    }
}

/// His and Computer's turns as the call screen lists them, newest last. A reducer over the call's
/// events, the twin of the web's: the same events in the same order give the same rows.
public struct ComputerTurnLog: Equatable, Sendable {
    public static let newConversationNote = "New conversation"

    public private(set) var rows: [ComputerTurnRow] = []
    private var nextLocalId = 0

    public init() {}

    /// Whether any turn of either side is in the list.
    public var hasTurns: Bool { rows.contains { $0.who != .note } }

    /// His turn, sent from this phone.
    public mutating func sent(id: String, text: String) {
        rows.append(ComputerTurnRow(id: id, who: .you, text: text, state: .sending))
    }

    /// The server's answer to one `turn_text`. A turn it took is marked sent; one it will never
    /// take leaves the list, and its text is returned for the field. Only a turn still sending is
    /// changed: a late answer to a resend never takes back a turn already confirmed.
    @discardableResult
    public mutating func answered(id: String, state: VoiceTurnState) -> String? {
        guard let index = rows.firstIndex(where: { $0.id == id && $0.who == .you }), rows[index].state == .sending
        else { return nil }
        switch state {
        case .taken:
            rows[index].state = .sent
            return nil
        case .late, .rejected:
            return rows.remove(at: index).text
        case .failed, .unrecognized:
            return nil
        }
    }

    /// Computer took a turn of his. Marks the newest row when it is his and not yet heard;
    /// otherwise the turn was not sent from here (Auto mode) and is added.
    public mutating func heard(_ text: String) {
        if let last = rows.indices.last, rows[last].who == .you, !rows[last].heard {
            rows[last].heard = true
            return
        }
        rows.append(ComputerTurnRow(id: makeLocalId(), who: .you, text: text, state: .sent, heard: true))
    }

    /// One sentence Computer is about to speak: it extends the answer still arriving, or starts
    /// one. A sentence equal to the last one appended is a repeat after a dropped synthesis
    /// connection and is dropped.
    public mutating func said(_ text: String) {
        let sentence = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sentence.isEmpty else { return }
        if let last = rows.indices.last, rows[last].who == .computer, rows[last].state == .speaking {
            guard rows[last].lastSentence != sentence else { return }
            rows[last].text += " " + sentence
            rows[last].lastSentence = sentence
            return
        }
        rows.append(
            ComputerTurnRow(id: makeLocalId(), who: .computer, text: sentence, state: .speaking, lastSentence: sentence)
        )
    }

    /// Computer is listening again: the answer that was arriving is complete.
    public mutating func listening() {
        finishSpeaking(as: .done)
    }

    /// A barge-in (`clear`) or his Stop: the answer that was arriving ends where it was cut.
    public mutating func stopped() {
        finishSpeaking(as: .stopped)
    }

    /// A fresh bus after the call had turns: Computer does not remember what came before.
    public mutating func ready(resumed: Bool) {
        guard !resumed, hasTurns else { return }
        rows.append(ComputerTurnRow(id: makeLocalId(), who: .note, text: Self.newConversationNote, state: .note))
    }

    /// Removes his rows that were never confirmed, returning their texts oldest first.
    public mutating func removeUnconfirmed() -> [String] {
        let unconfirmed = rows.filter { $0.who == .you && $0.state == .sending }
        rows.removeAll { $0.who == .you && $0.state == .sending }
        return unconfirmed.map(\.text)
    }

    private mutating func finishSpeaking(as state: ComputerTurnRow.Phase) {
        guard let index = rows.lastIndex(where: { $0.who == .computer }), rows[index].state == .speaking else { return }
        rows[index].state = state
    }

    private mutating func makeLocalId() -> String {
        nextLocalId += 1
        return "row-\(nextLocalId)"
    }
}

// MARK: - Turns not yet confirmed

/// His sent turns the server has not answered for yet, and when each is due to go out again.
public struct ComputerTurnOutbox: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public let id: String
        public let text: String
        /// When he pressed Send; `ago_s` is measured from here.
        public let pressedAt: Date
        public internal(set) var failures = 0
        /// When the next send is due; `nil` while not yet sent.
        public internal(set) var dueAt: Date?
    }

    public private(set) var entries: [Entry] = []

    public init() {}

    public var isEmpty: Bool { entries.isEmpty }

    public mutating func add(id: String, text: String, pressedAt: Date) {
        entries.append(Entry(id: id, text: text, pressedAt: pressedAt))
    }

    /// One send of `id` left at `now`: with no answer it goes again after
    /// `ComputerTurnRules.unansweredResendSeconds`.
    public mutating func noteSent(id: String, at now: Date) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].dueAt = now.addingTimeInterval(ComputerTurnRules.unansweredResendSeconds)
    }

    /// The server answered for `id`. Every answer but `failed` settles the turn.
    public mutating func answered(id: String, state: VoiceTurnState, at now: Date) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        switch state {
        case .failed:
            entries[index].failures += 1
            entries[index].dueAt = now.addingTimeInterval(
                ComputerTurnRules.retryDelay(afterFailures: entries[index].failures))
        case .taken, .late, .rejected, .unrecognized:
            entries.remove(at: index)
        }
    }

    /// The turns whose next send is due at `now`, oldest first.
    public func due(at now: Date) -> [Entry] {
        entries.filter { entry in entry.dueAt.map { $0 <= now } ?? true }
    }

    /// Every turn, oldest first, and the outbox emptied — the call ended.
    public mutating func drain() -> [Entry] {
        defer { entries = [] }
        return entries
    }
}

// MARK: - Timings

/// The moments of one turn that say where a slow answer spent its time, logged once per turn as
/// `turn <id8> stop_ms=<a> sent_to_taken_ms=<b> taken_to_first_audio_ms=<c>`.
public struct ComputerTurnTiming: Equatable, Sendable {
    public let id: String
    /// His press on Send.
    public let pressedAt: Date
    /// The words were complete and the turn first left for the socket.
    public internal(set) var sentAt: Date?
    public internal(set) var takenAt: Date?
    public internal(set) var firstAudioAt: Date?

    public init(id: String, pressedAt: Date) {
        self.id = id
        self.pressedAt = pressedAt
    }

    public var logLine: String {
        "turn \(ComputerTurnRules.shortId(id)) stop_ms=\(Self.ms(pressedAt, sentAt))"
            + " sent_to_taken_ms=\(Self.ms(sentAt, takenAt)) taken_to_first_audio_ms=\(Self.ms(takenAt, firstAudioAt))"
    }

    private static func ms(_ from: Date?, _ to: Date?) -> String {
        guard let from, let to else { return "-" }
        return String(Int((to.timeIntervalSince(from) * 1000).rounded()))
    }
}

// MARK: - The screen

/// What the turn-mode screen shows below the list: the status line and the controls. One answer
/// derived in one place, so the line, the buttons and the field cannot contradict each other.
/// Positions never move; a control that does nothing right now is disabled.
public struct ComputerTurnScreen: Equatable, Sendable {
    public enum Take: Equatable, Sendable {
        case none
        /// His voice turn is open; `seconds` since it began.
        case recording(seconds: Int)
        /// The take is stopping and its last words are on their way.
        case finishing
    }

    public struct Inputs: Equatable, Sendable {
        public var connection: ComputerCallConnectionState
        public var phase: String
        /// Computer's audio is playing or queued on this phone.
        public var computerAudible: Bool
        public var take: Take
        /// Send was pressed and waits for the take's words.
        public var sendQueued: Bool
        public var paused: Bool
        public var input: ComputerTurnInput
        public var fieldText: String

        public init(
            connection: ComputerCallConnectionState, phase: String, computerAudible: Bool, take: Take,
            sendQueued: Bool, paused: Bool, input: ComputerTurnInput, fieldText: String
        ) {
            self.connection = connection
            self.phase = phase
            self.computerAudible = computerAudible
            self.take = take
            self.sendQueued = sendQueued
            self.paused = paused
            self.input = input
            self.fieldText = fieldText
        }
    }

    public enum Left: Equatable, Sendable {
        case type, speak
    }

    public enum Primary: Equatable, Sendable {
        case send
        /// Send pressed while the take finishes; a press cancels the queued send.
        case sendingWhenWordsArrive
        case stop
    }

    public let status: String
    public let left: Left
    public let leftEnabled: Bool
    public let primary: Primary
    public let primaryEnabled: Bool
    /// While Stop holds the primary place, Send still sends what the field holds.
    public let sendBesideStop: Bool
    /// Whether the keyboard may edit the field: not while a live take rewrites it.
    public let fieldEditable: Bool
    /// Said under the field before Send is pressed: the field is over the server's limit.
    public let fieldWarning: String?

    init(
        status: String, left: Left, leftEnabled: Bool, primary: Primary, primaryEnabled: Bool,
        sendBesideStop: Bool, fieldEditable: Bool, fieldWarning: String? = nil
    ) {
        self.status = status
        self.left = left
        self.leftEnabled = leftEnabled
        self.primary = primary
        self.primaryEnabled = primaryEnabled
        self.sendBesideStop = sendBesideStop
        self.fieldEditable = fieldEditable
        self.fieldWarning = fieldWarning
    }

    public static func make(_ inputs: Inputs) -> ComputerTurnScreen {
        let check = ComputerTurnRules.sendCheck(field: inputs.fieldText)
        let tooLong = check == .tooLong
        let hasText = check != .empty && !tooLong
        let warning = tooLong ? ComputerTurnRules.tooLongMessage : nil
        let preferred: Left = inputs.input == .voice ? .type : .speak

        if inputs.connection != .active {
            let status = inputs.connection == .connecting ? "Connecting…" : "Reconnecting…"
            return ComputerTurnScreen(
                status: inputs.connection == .idle ? "Call ended." : status, left: preferred, leftEnabled: false,
                primary: .send, primaryEnabled: false, sendBesideStop: false, fieldEditable: inputs.take == .none)
        }
        if inputs.sendQueued {
            return ComputerTurnScreen(
                status: "Finishing your words…", left: .type, leftEnabled: false, primary: .sendingWhenWordsArrive,
                primaryEnabled: true, sendBesideStop: false, fieldEditable: false)
        }
        if case let .recording(seconds) = inputs.take {
            return ComputerTurnScreen(
                status: "Listening · \(seconds / 60):\(String(format: "%02d", seconds % 60))", left: .type,
                leftEnabled: true, primary: .send, primaryEnabled: true, sendBesideStop: false, fieldEditable: false)
        }
        if inputs.take == .finishing {
            return ComputerTurnScreen(
                status: "Finishing your words…", left: .type, leftEnabled: false, primary: .send,
                primaryEnabled: false, sendBesideStop: false, fieldEditable: false)
        }
        let thinking = inputs.phase == "generating"
        if thinking || inputs.phase == "speaking" || inputs.computerAudible {
            return ComputerTurnScreen(
                status: inputs.computerAudible || inputs.phase == "speaking" ? "Speaking…" : "Thinking…",
                left: preferred, leftEnabled: true, primary: .stop, primaryEnabled: true, sendBesideStop: hasText,
                fieldEditable: true, fieldWarning: warning)
        }
        return ComputerTurnScreen(
            status: inputs.paused
                ? ComputerTurnRules.pausedMessage : inputs.input == .voice ? "Listening…" : "Your turn",
            left: inputs.paused ? .speak : preferred, leftEnabled: true, primary: .send, primaryEnabled: hasText,
            sendBesideStop: false, fieldEditable: true, fieldWarning: warning)
    }
}

// MARK: - When the microphone may open, when a turn pauses

/// Opens the microphone only once Computer has been quiet for `listenDebounceSeconds`: phase
/// `listening`, nothing queued or playing, both holding the whole time.
public struct ComputerListenDebounce: Equatable, Sendable {
    private var quietSince: Date?

    public init() {}

    /// Feeds what holds at `now`; returns whether the microphone may open.
    public mutating func update(quiet: Bool, at now: Date) -> Bool {
        guard quiet else {
            quietSince = nil
            return false
        }
        let since = quietSince ?? now
        quietSince = since
        return now.timeIntervalSince(since) >= ComputerTurnRules.listenDebounceSeconds
    }

    public mutating func reset() {
        quietSince = nil
    }
}

/// Pauses a voice turn whose words did not change for `pauseSeconds`.
public struct ComputerTurnPauseClock: Equatable, Sendable {
    private var lastText: String?
    private var changedAt: Date?

    public init() {}

    /// A voice turn opened at `now` with the field holding `text`.
    public mutating func begin(text: String, at now: Date) {
        lastText = text
        changedAt = now
    }

    /// Feeds the field as it is at `now`; returns whether the turn is due to pause.
    public mutating func observe(text: String, at now: Date) -> Bool {
        guard let changedAt else { return false }
        if text != lastText {
            lastText = text
            self.changedAt = now
            return false
        }
        return now.timeIntervalSince(changedAt) >= ComputerTurnRules.pauseSeconds
    }

    public mutating func end() {
        lastText = nil
        changedAt = nil
    }
}
