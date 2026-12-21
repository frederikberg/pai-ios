import Foundation

/// The background push with which the server asks the picked phone for one fix
/// (`pai_kind` `location_request`), and which fix answers it. Pure, so the rules are tested on Linux.
public enum LocationRequestPush {
    public static let kind = "location_request"
    /// How long the woken app waits for a fix before telling iOS it is done: inside Apple's
    /// background budget of about 30 seconds, and inside the server's own wait.
    public static let fixTimeout: Duration = .seconds(20)
    /// A fix stamped this much before the request still answers it: the location manager may hand
    /// over a fix it took moments earlier.
    static let answerSlack: TimeInterval = 10

    /// Whether a background push's payload asks for a fix.
    public static func isRequest(_ payload: [String: String]) -> Bool {
        payload[AlarmDelivery.kindKey] == kind
    }

    /// Whether a fix taken at `fixTakenAt` answers a request made at `askedAt`. An older one, such
    /// as a significant change iOS held back, is sent all the same but does not end the request.
    public static func answers(fixTakenAt: Date, askedAt: Date) -> Bool {
        fixTakenAt >= askedAt.addingTimeInterval(-answerSlack)
    }
}
