import Foundation

/// One cut of a reply, synthesised on demand. `durationMs` is exact once `ready`, else `nil` and
/// `estMs` is the estimate.
public struct PlaybackSegment: Codable, Sendable, Equatable {
    public let index: Int
    public let chars: Int
    public let estMs: Int
    public let durationMs: Int?
    public let ready: Bool

    enum CodingKeys: String, CodingKey {
        case index, chars, ready
        case estMs = "est_ms"
        case durationMs = "duration_ms"
    }

    public init(index: Int, chars: Int, estMs: Int, durationMs: Int? = nil, ready: Bool = false) {
        self.index = index
        self.chars = chars
        self.estMs = estMs
        self.durationMs = durationMs
        self.ready = ready
    }
}

/// This person's characters read aloud today against their daily ceiling. An older backend names
/// the same two numbers `credits_used` and `daily_credit_cap`; keys beyond these are ignored.
public struct PlaybackUsage: Codable, Sendable, Equatable {
    public let charsUsed: Int
    public let dailyCharCap: Int?
    public let resetsAt: String

    enum CodingKeys: String, CodingKey {
        case charsUsed = "chars_used"
        case dailyCharCap = "daily_char_cap"
        case resetsAt = "resets_at"
        case creditsUsed = "credits_used"
        case dailyCreditCap = "daily_credit_cap"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let used = try container.decodeIfPresent(Int.self, forKey: .charsUsed) {
            charsUsed = used
            dailyCharCap = try container.decodeIfPresent(Int.self, forKey: .dailyCharCap)
        } else {
            charsUsed = try container.decode(Int.self, forKey: .creditsUsed)
            dailyCharCap = try container.decodeIfPresent(Int.self, forKey: .dailyCreditCap)
        }
        resetsAt = try container.decode(String.self, forKey: .resetsAt)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(charsUsed, forKey: .charsUsed)
        try container.encode(dailyCharCap, forKey: .dailyCharCap)
        try container.encode(resetsAt, forKey: .resetsAt)
    }
}

/// `GET /api/session/{id}/playback/{message_id}`: free, synthesises nothing.
public struct PlaybackManifest: Codable, Sendable, Equatable {
    public let messageId: Int
    public let voiceId: String?
    public let model: String
    public let segments: [PlaybackSegment]
    public let usage: PlaybackUsage

    enum CodingKeys: String, CodingKey {
        case model, segments, usage
        case messageId = "message_id"
        case voiceId = "voice_id"
    }
}

/// A playback route refused. Its `detail` is an object (`code`, `message`) rather than the string
/// every other route answers, so `PaiError` would have shown it as a decoding failure; `message`
/// is the sentence to show the person as it is.
public struct PlaybackRefusal: Error, Sendable, Equatable {
    public let status: Int
    /// `playback_cap_reached`, `playback_synthesis_failed`, `playback_not_configured`. Absent on a plain 404 or a proxy answer.
    public let code: String?
    public let message: String

    public init(status: Int, code: String?, message: String) {
        self.status = status
        self.code = code
        self.message = message
    }

    /// 404 means the reply has nothing to read aloud.
    public var isNothingToRead: Bool { status == 404 }

    /// Refusals about one part alone (its voice failed on that text): the player skips the part and
    /// plays on. Every other refusal is a limit that would refuse the next part too, so it stops.
    public static let partFailureCodes: Set<String> = ["playback_synthesis_failed"]

    public var isPartFailure: Bool { code.map(Self.partFailureCodes.contains) ?? false }

    /// What a part that failed earlier answers with when it is asked for again.
    static let unreadablePart = PlaybackRefusal(
        status: 502, code: "playback_synthesis_failed", message: "This part could not be read aloud.")

    /// Reads a refusal from an error response's body.
    public static func parse(status: Int, body: Data) -> PlaybackRefusal {
        struct Body: Decodable {
            struct Detail: Decodable {
                let code: String?
                let message: String?
            }
            enum Shape {
                case object(Detail)
                case text(String)
            }
            let shape: Shape?

            enum CodingKeys: String, CodingKey { case detail }

            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                if let detail = try? container.decode(Detail.self, forKey: .detail) {
                    shape = .object(detail)
                } else if let text = try? container.decode(String.self, forKey: .detail) {
                    shape = .text(text)
                } else {
                    shape = nil
                }
            }
        }
        switch (try? JSONDecoder().decode(Body.self, from: body))?.shape {
        case let .object(detail)?:
            return PlaybackRefusal(
                status: status, code: detail.code, message: detail.message ?? "HTTP \(status)")
        case let .text(text)?:
            return PlaybackRefusal(status: status, code: nil, message: text)
        case nil:
            return PlaybackRefusal(status: status, code: nil, message: "HTTP \(status)")
        }
    }
}

/// One voice of the read-aloud model, as `GET /api/playback/voices` lists it.
public struct PlaybackVoiceChoice: Codable, Sendable, Equatable, Identifiable {
    public let voiceId: String
    public let name: String
    /// A BCP 47 tag such as `de-DE`, when the voice says.
    public let language: String?
    public let gender: String?

    public var id: String { voiceId }

    /// What the picker shows: the name, with the language when there is one.
    public var label: String { language.map { "\(name) (\($0))" } ?? name }

    enum CodingKeys: String, CodingKey {
        case name, language, gender
        case voiceId = "voice_id"
    }

    public init(voiceId: String, name: String, language: String? = nil, gender: String? = nil) {
        self.voiceId = voiceId
        self.name = name
        self.language = language
        self.gender = gender
    }
}

/// `GET /api/playback/voices`: what a person can pick from. An older backend names the list
/// `elevenlabs`; it is read when `voices` is absent.
public struct PlaybackVoices: Codable, Sendable, Equatable {
    /// The read-aloud model the voices belong to (`wavenet`, `neural2`, `chirp3-hd`); `nil` from
    /// an older backend.
    public let model: String?
    /// The voices of that model in the person's language; empty while Google cannot be read.
    public let voices: [PlaybackVoiceChoice]
    /// The voice of everyone who has not picked their own.
    public let defaultVoiceId: String
    public let builtinVoiceId: String

    enum CodingKeys: String, CodingKey {
        case model, voices, elevenlabs
        case defaultVoiceId = "default_voice_id"
        case builtinVoiceId = "builtin_voice_id"
    }

    public init(
        model: String? = nil, voices: [PlaybackVoiceChoice], defaultVoiceId: String, builtinVoiceId: String
    ) {
        self.model = model
        self.voices = voices
        self.defaultVoiceId = defaultVoiceId
        self.builtinVoiceId = builtinVoiceId
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        model = try container.decodeIfPresent(String.self, forKey: .model)
        voices =
            try container.decodeIfPresent([PlaybackVoiceChoice].self, forKey: .voices)
            ?? container.decode([PlaybackVoiceChoice].self, forKey: .elevenlabs)
        defaultVoiceId = try container.decode(String.self, forKey: .defaultVoiceId)
        builtinVoiceId = try container.decode(String.self, forKey: .builtinVoiceId)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(model, forKey: .model)
        try container.encode(voices, forKey: .voices)
        try container.encode(defaultVoiceId, forKey: .defaultVoiceId)
        try container.encode(builtinVoiceId, forKey: .builtinVoiceId)
    }

    /// What the default voice is called: its name from the list, else its id.
    public var defaultVoiceLabel: String {
        voices.first { $0.voiceId == defaultVoiceId }?.label ?? defaultVoiceId
    }
}

/// `GET /api/playback/usage` (owner only): the billing month's characters read aloud, per model
/// against its free allowance and per person.
public struct PlaybackMonthUsage: Codable, Sendable, Equatable {
    public struct ModelLine: Codable, Sendable, Equatable, Identifiable {
        public let model: String
        public let label: String
        public let chars: Int
        public let freeChars: Int
        public let billedUsd: Double

        public var id: String { model }

        enum CodingKeys: String, CodingKey {
            case model, label, chars
            case freeChars = "free_chars"
            case billedUsd = "billed_usd"
        }
    }

    public struct PersonLine: Codable, Sendable, Equatable, Identifiable {
        /// Both are `nil` for characters no person owns (a deleted account).
        public let userId: String?
        public let name: String?
        public let chars: Int

        public var id: String { userId ?? name ?? "unknown" }
        public var displayName: String { name ?? "Unknown person" }

        enum CodingKeys: String, CodingKey {
            case name, chars
            case userId = "user_id"
        }
    }

    /// `YYYY-MM`.
    public let month: String
    public let totalChars: Int
    public let models: [ModelLine]
    public let people: [PersonLine]

    enum CodingKeys: String, CodingKey {
        case month, models, people
        case totalChars = "total_chars"
    }
}
