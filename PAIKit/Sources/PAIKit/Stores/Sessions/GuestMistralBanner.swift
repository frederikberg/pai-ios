import Foundation

/// What stands above a guest's composer on a Mistral session once the guests' shared part of the
/// Mistral week, or the plan's own week, is used up: sending would be refused (the text stays in the composer), so the banner
/// says so before the guest types and offers the way on, this chat on a Claude model.
public struct GuestMistralBanner: Equatable, Sendable {
    public let message: String
    /// The Claude model the button switches to; `nil` when the catalogue lists none, which leaves no
    /// button.
    public let switchTarget: String?

    public static let switchButton = "Switch to Claude"

    /// `nil` unless the person is a guest, the session answers from the Mistral plan and the offer
    /// says the share or the plan's week is used up. Nothing for the owner, who is never capped by the
    /// share, and nothing while the share is merely unknown.
    @MainActor
    public static func make(
        isGuest: Bool, session: Session, live: TranscriptStore.LiveSessionStatus?, catalog: SessionModelCatalog,
        startModel: String?, now: Date = Date(), timeZone: TimeZone = .current, locale: Locale = .current
    ) -> GuestMistralBanner? {
        guard isGuest, let offer = catalog.mistralOffer, !offer.available,
            offer.reason == MistralOffer.guestShareUsedUp || offer.reason == MistralOffer.planUsedUp,
            SessionModelSwitch.billing(session, live: live, catalog: catalog) == "mistral_plan"
        else { return nil }
        let refills = offer.until.flatMap(IsoTimestamp.date(from:)).map {
            " It refills " + UsageMoment.text($0, now: now, timeZone: timeZone, locale: locale) + "."
        }
        let lead: String
        if offer.reason == MistralOffer.planUsedUp {
            lead = (ModelPickerSections.offerSentence(offer, now: now, timeZone: timeZone, locale: locale) ?? "") + "."
        } else {
            lead = "The guests’ Mistral share for this week is used up." + (refills ?? "")
        }
        let message = lead + " Sending here is refused until then; what you type stays in the composer."
        return GuestMistralBanner(
            message: message,
            switchTarget: claudeSwitchTarget(
                models: catalog.models, startModel: startModel, defaultModel: catalog.defaultModel))
    }

    /// The Claude model this chat switches to: the person's start model when it is a Claude one,
    /// else the instance default, else the first Claude entry on offer.
    public static func claudeSwitchTarget(models: [SessionModelInfo], startModel: String?, defaultModel: String?)
        -> String?
    {
        let claude = models.filter { !$0.isOtherEngine }
        for wanted in [startModel, defaultModel] {
            if let wanted, let hit = claude.first(where: { $0.id == wanted }) { return hit.id }
        }
        return claude.first?.id
    }
}
