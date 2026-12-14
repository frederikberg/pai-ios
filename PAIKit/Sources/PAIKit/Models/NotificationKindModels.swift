import Foundation

/// One notification kind as `GET /api/settings` serves it (`notification_kinds`): the words a
/// screen shows, the person's keys for it and the devices it can reach. Every notification screen
/// draws from this list alone, so a kind the server adds needs no change here.
public struct NotificationKindInfo: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let label: String
    public let help: String
    /// The person's registry key that turns the kind off everywhere, mail included.
    public let everywhereKey: String
    /// The person's registry key for the kind's mail; `nil` for a kind that never mails.
    public let mailKey: String?
    /// Pushed while the person is using a PAI client.
    public let pushedInUse: Bool
    /// Whether its notifications land in the Notifications inbox.
    public let inFeed: Bool
    /// The `PaiNotification.kind` values its rows carry (`sessions` → `agent`); empty when it has none.
    public let kinds: [String]
    /// The kinds of device (`iphone`, `android`, `browser`) a push of it can reach; `nil` when the
    /// server names none, which reads as every device.
    public let reaches: [String]?

    enum CodingKeys: String, CodingKey {
        case id, label, help, kinds, reaches
        case everywhereKey = "everywhere_key"
        case mailKey = "mail_key"
        case pushedInUse = "pushed_in_use"
        case inFeed = "in_feed"
    }

    public init(
        id: String, label: String, help: String = "", everywhereKey: String? = nil, mailKey: String? = nil,
        pushedInUse: Bool = false, inFeed: Bool = true, kinds: [String] = [], reaches: [String]? = nil
    ) {
        self.id = id
        self.label = label
        self.help = help
        self.everywhereKey = everywhereKey ?? "notify_\(id)"
        self.mailKey = mailKey
        self.pushedInUse = pushedInUse
        self.inFeed = inFeed
        self.kinds = kinds
        self.reaches = reaches
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? id
        help = try c.decodeIfPresent(String.self, forKey: .help) ?? ""
        everywhereKey = try c.decodeIfPresent(String.self, forKey: .everywhereKey) ?? "notify_\(id)"
        mailKey = try c.decodeIfPresent(String.self, forKey: .mailKey)
        pushedInUse = try c.decodeIfPresent(Bool.self, forKey: .pushedInUse) ?? false
        inFeed = try c.decodeIfPresent(Bool.self, forKey: .inFeed) ?? true
        kinds = try c.decodeIfPresent([String].self, forKey: .kinds) ?? []
        reaches = try c.decodeIfPresent([String].self, forKey: .reaches)
    }

    /// Whether a push of this kind can reach `device` at all (an alarm never reaches a browser).
    public func reaches(_ device: PushDevice) -> Bool {
        reaches.map { $0.contains(device.kind.wireValue) } ?? true
    }
}
