import Foundation
import Observation

public protocol SessionOfferApiClient: Sendable {
    func getSessionTypes() async throws -> [SessionType]
    func getUsageCredit() async throws -> GuestCredit
}

extension PaiApiClient: SessionOfferApiClient {}

/// What the server offers a guest to start, and how far they are through the month's ultra-fast.
/// Both are read for a guest only. The offered types are kept on the phone, so that a shortcut
/// pressed before the server answers already offers what the guest may start.
@MainActor
@Observable
public final class SessionOfferStore {
    static let storageKey = "guestSessionOffer"

    /// `nil` for anyone who is not known to be a guest.
    public private(set) var guestTypes: [SessionType]?
    public private(set) var credit: GuestCredit?
    /// The namespace last picked on this phone for a chat or a report, by slug.
    public private(set) var chosenSpace: String?

    /// Why the server refused the last new chat, until the next send. The new-session screen shows
    /// it: as a sheet, it covers the toasts.
    public var newChatRefusal: String?

    @ObservationIgnored private let storage: SettingsKeyValueStore?

    public init(storage: SettingsKeyValueStore?) {
        self.storage = storage
        guestTypes = storage?.value(forKey: Self.storageKey)
        chosenSpace = storage?.value(forKey: GuestSpace.storageKey)
    }

    /// The server's answer for the signed-in person joined to what their role allows. Until the
    /// role is known, a phone that last served a guest stays a guest's.
    public func capabilities(for known: Capabilities) -> Capabilities {
        if known.isKnown { return Capabilities(role: known.role, offeredTypes: guestTypes) }
        guard let guestTypes else { return known }
        return Capabilities(role: .guest, offeredTypes: guestTypes)
    }

    public var spaces: [GuestSpace] { GuestSpace.spaces(in: guestTypes ?? []) }

    public var space: GuestSpace? { GuestSpace.resolve(chosen: chosenSpace, among: spaces) }

    public func choose(space slug: String) {
        chosenSpace = slug
        storage?.setValue(slug, forKey: GuestSpace.storageKey)
    }

    /// Reads what a guest is offered and what is left of their month. Anyone else holds neither.
    /// A failed read keeps the last answer.
    public func refresh(role: UserRole?, api: some SessionOfferApiClient) async {
        guard role == .guest else {
            if role != nil { clear() }
            return
        }
        if let types = try? await api.getSessionTypes() {
            guestTypes = types
            storage?.setValue(types, forKey: Self.storageKey)
        }
        if let fresh = try? await api.getUsageCredit() { credit = fresh }
    }

    public func refreshCredit(api: some SessionOfferApiClient) async {
        if let fresh = try? await api.getUsageCredit() { credit = fresh }
    }

    /// The allowance to show, while ultra-fast is switched on for this guest.
    public var creditDisplay: GuestCreditDisplay? {
        guard let credit, credit.enabled, let share = credit.share else { return nil }
        return GuestCreditDisplay(share)
    }

    public func clear() {
        guestTypes = nil
        credit = nil
        chosenSpace = nil
        newChatRefusal = nil
        storage?.setValue([SessionType]?.none, forKey: Self.storageKey)
        storage?.setValue(String?.none, forKey: GuestSpace.storageKey)
    }
}
