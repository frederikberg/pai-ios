import Foundation

/// The one table of what each thing is called, which SF Symbol draws it and which hue it has, on
/// every screen, control and shortcut of this app. The raw value is the id of the same thing in
/// the shared vocabulary (`Tests/PAIKitTests/Resources/signs.json`, a byte-identical copy of
/// pai-cloud's `shared/signs.json`), which `SignsTests` holds this table to. A thing without an
/// SF Symbol in that file is one this app does not have.
///
/// A new sign is a line in the shared file first.
public enum Sign: String, CaseIterable, Sendable {
    case session = "app:sessions"
    case ultrafast = "kind:ultrafast"
    case fast = "kind:fast"
    case home = "kind:home"
    case folder
    case computer = "app:computer"
    case trainer = "app:trainer"
    case supervisor = "kind:supervisor"
    case noMemory = "no-memory"
    case hideSession = "hide-session"
    case subagents
    case terminal
    case scheduled = "app:scheduler"
    case transfer
    case moveTo = "move-to"
    case takeOff = "take-off"
    case apps
    case quickActions = "app:quick-actions"
    case todos = "app:todos"
    case newTodo = "new-todo"
    case bell
    case reports = "app:reports"
    case openItems = "open-items"
    case alarm = "app:alarm"
    case weather = "app:weather"
    case usage = "app:usage"
    case me = "app:me"
    case selfReport = "self-report"
    case notes = "app:notes"
    case arc = "app:arc"
    case canteen = "app:canteen"
    case browser = "app:browser"
    case settings
    case help
    case starting = "state:starting"
    case working = "state:working"
    case done = "state:done"
    case waiting = "state:blocked"
    case attention = "state:error"
    case closed = "state:closed"
    case pin
    case add = "new-session"
    case send
    case sendNow = "send-now"
    case moveToBackground = "move-to-background"
    case stop
    case undoSend = "undo-send"
    case dictate = "microphone"
    case mute
    case call
    case listen
    case readRepliesAloud = "read-replies-aloud"
    case takePhoto = "take-photo"
    case addPhoto = "add-photo"
    case addFile = "add-file"
    case question = "decision"
    case reportProblem = "feedback"
    case warning = "plan-alert"
    case lock
    case guestShare = "guest-usage"
    case model
    case closeSession = "close-session"
    case summariseAndClose = "summarise-and-close"
    case exportTranscript = "export-transcript"
    case fromHere = "from-here"
    case findByMeaning = "find-by-meaning"
    case pausePush = "pause-push"
    case link
    case notificationsApp = "app:notifications"
    case desk
    case welcome
    case attach
    case reminder
    case read
    case unread
    case temporaryNote = "temporary-note"
    case pastMessages = "past-messages"
    case pastRecordings = "past-recordings"
    case grantSecrets = "grant-secrets"
    case restore
    case endCall = "end-call"
    case picturesAsText = "pictures-as-text"
    case unarchive
    case filter
    case goTo = "go-to"
    case voices
    case location
    case skill
    case horizon = "todo:horizon"
    case conversationOnly = "conversation-only"

    public struct Entry: Sendable, Equatable {
        public let name: String
        public let short: String?
        /// As the shared file writes it: a state's is a shape (`dot`, `ring`), a dot with a mark
        /// (`dot+…`), everything else an SF Symbol name.
        public let drawing: String
        public let hue: SignHue

        init(_ name: String, _ short: String?, _ drawing: String, _ hue: SignHue) {
            self.name = name
            self.short = short
            self.drawing = drawing
            self.hue = hue
        }
    }

    public var entry: Entry {
        switch self {
        case .session: Entry("Session", nil, "bubble.left.and.bubble.right", .blue)
        case .ultrafast: Entry("Ultra-fast", nil, "hare", .green)
        case .fast: Entry("Fast", nil, "bolt", .amber)
        case .home: Entry("Home", nil, "house", .blue)
        case .folder: Entry("Folder", nil, "folder", .neutral)
        case .computer: Entry("Computer", nil, "waveform.circle", .blue)
        case .trainer: Entry("Trainer", nil, "graduationcap", .fuchsia)
        case .supervisor: Entry("Supervisor", nil, "checkmark.shield", .neutral)
        case .noMemory: Entry("No memory", nil, "eye.slash", .neutral)
        case .hideSession: Entry("Hide", nil, "text.badge.xmark", .neutral)
        case .subagents: Entry("Subagents", nil, "person.2", .neutral)
        case .terminal: Entry("Terminal", nil, "terminal", .neutral)
        case .scheduled: Entry("Scheduled", nil, "calendar.badge.clock", .sky)
        case .transfer: Entry("Transfer", nil, "paperplane", .neutral)
        case .moveTo: Entry("Move to…", nil, "arrow.left.arrow.right", .blue)
        case .takeOff: Entry("Take off", nil, "xmark", .neutral)
        case .apps: Entry("Apps", nil, "square.grid.2x2", .neutral)
        case .quickActions: Entry("Quick Actions", nil, "hand.tap", .violet)
        case .todos: Entry("Todos", nil, "checklist", .green)
        case .newTodo: Entry("New todo", nil, "text.badge.plus", .green)
        case .bell: Entry("Notifications", nil, "bell", .rose)
        case .reports: Entry("Reports", nil, "doc.text", .indigo)
        case .openItems: Entry("Open items", nil, "tray.full", .indigo)
        case .alarm: Entry("Alarm", nil, "alarm", .amber)
        case .weather: Entry("Weather", nil, "cloud.rain", .sky)
        case .usage: Entry("Usage", nil, "gauge.with.dots.needle.33percent", .teal)
        case .me: Entry("Me", nil, "leaf", .rose)
        case .selfReport: Entry("Self-report", nil, "pencil.line", .amber)
        case .notes: Entry("Notes", nil, "note.text", .amber)
        case .arc: Entry("ARC", nil, "point.3.connected.trianglepath.dotted", .indigo)
        case .canteen: Entry("Canteen", nil, "fork.knife", .green)
        case .browser: Entry("Browser", nil, "globe", .blue)
        case .settings: Entry("Settings", nil, "gearshape", .neutral)
        case .help: Entry("Help", nil, "lifepreserver", .neutral)
        case .starting: Entry("Starting…", "Starting", "dot", .blue400)
        case .working: Entry("Working", nil, "ring", .green)
        case .done: Entry("Done", nil, "dot", .green)
        case .waiting: Entry("Waiting on you", "Waiting", "dot+questionmark.circle.fill", .amber)
        case .attention: Entry("Needs attention", "Attention", "dot+exclamationmark.circle.fill", .red)
        case .closed: Entry("Closed", nil, "dot", .grey)
        case .pin: Entry("Pinned", "Pin", "pin", .neutral)
        case .add: Entry("Add", "+", "plus", .neutral)
        case .send: Entry("Send", nil, "arrow.up.circle.fill", .blue)
        case .sendNow: Entry("Send now", nil, "arrow.up.to.line", .neutral)
        case .moveToBackground: Entry("Move to background", "Background", "arrow.down.to.line", .neutral)
        case .stop: Entry("Stop", nil, "stop.fill", .neutral)
        case .undoSend: Entry("Undo send", nil, "arrow.uturn.backward", .neutral)
        case .dictate: Entry("Dictate", nil, "mic", .neutral)
        case .mute: Entry("Mute", nil, "mic.slash", .neutral)
        case .call: Entry("Call", nil, "phone", .neutral)
        case .listen: Entry("Listen", nil, "play.fill", .neutral)
        case .readRepliesAloud: Entry("Read replies aloud", "Read aloud", "headphones", .neutral)
        case .takePhoto: Entry("Take photo", "Camera", "camera", .neutral)
        case .addPhoto: Entry("Add photo", "Photo", "photo.on.rectangle", .neutral)
        case .addFile: Entry("Add file", "File", "paperclip", .neutral)
        case .question: Entry("Question", nil, "questionmark.circle", .amber)
        case .reportProblem: Entry("Report a problem", nil, "exclamationmark.bubble", .neutral)
        case .warning: Entry("Warning", nil, "exclamationmark.triangle.fill", .red)
        case .lock: Entry("Lock", nil, "lock", .neutral)
        case .guestShare: Entry("Guests' share", "Share", "hourglass", .neutral)
        case .model: Entry("Model", nil, "cpu", .neutral)
        case .closeSession: Entry("Close session", "Close", "power", .neutral)
        case .summariseAndClose:
            Entry("Summarise and close", "Summarise", "arrow.down.right.and.arrow.up.left", .neutral)
        case .exportTranscript: Entry("Export transcript", "Export", "square.and.arrow.down", .neutral)
        case .fromHere: Entry("Clone or reset from here", "From here", "arrow.triangle.branch", .neutral)
        case .findByMeaning: Entry("Find by meaning, Describe it", nil, "sparkles", .violet)
        case .pausePush: Entry("Pause notifications", nil, "bell.slash", .rose)
        case .link: Entry("Link", nil, "link", .neutral)
        case .notificationsApp: Entry("Notifications", nil, "bell", .rose)
        case .desk: Entry("Desk", nil, "pin", .neutral)
        case .welcome: Entry("Welcome", nil, "hand.wave", .neutral)
        case .attach: Entry("Add to the message", nil, "plus", .neutral)
        case .reminder: Entry("Reminder", nil, "bell.badge", .sky)
        case .read: Entry("Read", nil, "checkmark.circle", .neutral)
        case .unread: Entry("Unread", nil, "circle", .neutral)
        case .temporaryNote: Entry("Temporary note", nil, "note.text.badge.plus", .neutral)
        case .pastMessages: Entry("Past messages", nil, "text.bubble", .neutral)
        case .pastRecordings: Entry("Past recordings", nil, "recordingtape", .neutral)
        case .grantSecrets: Entry("Grant secrets", nil, "key", .neutral)
        case .restore: Entry("Restore earlier version", nil, "arrow.counterclockwise", .neutral)
        case .endCall: Entry("End call", nil, "phone.down", .neutral)
        case .picturesAsText: Entry("Send pictures as text", nil, "text.viewfinder", .neutral)
        case .unarchive: Entry("Unarchive", nil, "tray.and.arrow.up", .neutral)
        case .filter: Entry("Filter", nil, "slider.horizontal.3", .neutral)
        case .goTo: Entry("Go to", nil, "arrow.right.circle", .neutral)
        case .voices: Entry("Voices", nil, "person.wave.2", .neutral)
        case .location: Entry("Location", nil, "location", .neutral)
        case .skill: Entry("Skill", nil, "book", .neutral)
        case .horizon: Entry("How soon", nil, "circle.dashed", .neutral)
        case .conversationOnly: Entry("Conversation only", nil, "rectangle.compress.vertical", .neutral)
        }
    }

    public var name: String { entry.name }
    public var hue: SignHue { entry.hue }

    /// The SF Symbol of this thing; for a state with a mark, the mark beside its dot.
    public var symbol: String {
        let drawing = entry.drawing
        guard drawing.hasPrefix("dot+") else { return drawing }
        return String(drawing.dropFirst(4))
    }

    /// The same sign filled, for tiles, controls, rows' marks and selected tabs: a filled and an
    /// outlined drawing of one glyph are one sign. The outline where the set has no filled one.
    public var filled: String {
        Self.hasFilledVariant.contains(symbol) ? symbol + ".fill" : symbol
    }

    /// The outline of a sign the shared file names filled.
    public var outline: String {
        symbol.hasSuffix(".fill") ? String(symbol.dropLast(5)) : symbol
    }

    /// Every SF Symbol name this table can hand out.
    public static var allSymbolNames: Set<String> {
        var names: Set<String> = []
        for sign in allCases where !["dot", "ring"].contains(sign.entry.drawing) {
            names.formUnion([sign.symbol, sign.filled, sign.outline])
        }
        return names
    }

    private static let hasFilledVariant: Set<String> = [
        "alarm", "arrow.right.circle", "bell", "bell.slash", "bolt", "bubble.left.and.bubble.right", "camera",
        "exclamationmark.bubble", "folder", "graduationcap", "hand.tap", "hare", "house", "leaf", "location", "mic",
        "person.2", "phone",
        "pin", "questionmark.circle", "waveform.circle",
    ]

    // MARK: - Kinds of session

    /// The kind whose sign a session type wears: the one the server names, and for a server that
    /// names none, the one its id stands for. `nil` leaves the type to its own emoji.
    public static func ofSessionType(id: String, sign: String?) -> Sign? {
        if let sign, let named = Sign(rawValue: sign) { return named }
        switch id {
        case "home": return .home
        case "fast": return .fast
        case "ultrafast": return .ultrafast
        case "custom", "folder": return .folder
        default: return id.hasPrefix("ns-") ? .session : nil
        }
    }
}

/// The hues of the vocabulary, each with a light and a dark value in the asset catalog
/// (`Colors/Hue/`). `neutral` is the screen's own secondary text colour.
public enum SignHue: String, CaseIterable, Sendable {
    case blue
    case blue400 = "blue-400"
    case green
    case amber
    case red
    case sky
    case rose
    case violet
    case teal
    case indigo
    case fuchsia
    case grey
    case neutral
}

#if canImport(SwiftUI)
    import SwiftUI

    extension SignHue {
        public var color: Color {
            switch self {
            case .blue: PaiPalette.Hue.blue
            case .blue400: PaiPalette.Hue.blue400
            case .green: PaiPalette.Hue.green
            case .amber: PaiPalette.Hue.amber
            case .red: PaiPalette.Hue.red
            case .sky: PaiPalette.Hue.sky
            case .rose: PaiPalette.Hue.rose
            case .violet: PaiPalette.Hue.violet
            case .teal: PaiPalette.Hue.teal
            case .indigo: PaiPalette.Hue.indigo
            case .fuchsia: PaiPalette.Hue.fuchsia
            case .grey: PaiPalette.Hue.grey
            case .neutral: PaiPalette.Semantic.textSecondary
            }
        }
    }

    extension Sign {
        public var color: Color { hue.color }
    }
#endif
