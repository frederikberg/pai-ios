import Foundation

/// A namespace a guest can keep a chat or a report in, read off the session types offered.
public struct GuestSpace: Equatable, Sendable, Identifiable {
    public let slug: String
    public let name: String
    /// Others read what is kept here.
    public let shared: Bool

    public var id: String { slug }

    public init(slug: String, name: String, shared: Bool) {
        self.slug = slug
        self.name = name
        self.shared = shared
    }

    static let typePrefix = "ns-"

    public static func isSpaceType(_ id: String) -> Bool { id.hasPrefix(typePrefix) }

    public static func spaces(in types: [SessionType]) -> [GuestSpace] {
        types.filter { isSpaceType($0.id) }.map {
            GuestSpace(slug: String($0.id.dropFirst(typePrefix.count)), name: $0.name, shared: $0.shared == true)
        }
    }

    /// Where the next chat is kept: the chosen namespace while the guest still has it, else their
    /// only one, else the first nobody else reads. `nil` when all of several are shared: that is
    /// theirs to say.
    public static func resolve(chosen: String?, among spaces: [GuestSpace]) -> GuestSpace? {
        let own = spaces.count == 1 ? spaces.first : spaces.first { !$0.shared }
        return spaces.first { $0.slug == chosen } ?? own
    }

    /// What is said under the chooser; `nil` where nobody else reads it.
    public static func readersNote(_ space: GuestSpace?) -> String? {
        guard let space else { return "Choose where this is kept. Others in that space can read it." }
        return space.shared ? "Everyone in \(space.name) can read this." : nil
    }

    /// Where the last pick is kept on this phone.
    public static let storageKey = "guestSpace"
}
