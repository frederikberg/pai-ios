import Foundation

/// One group of a model picker: the entries of one engine under the server's own header and
/// caption. A server that sends no groups gives one section with none.
public struct ModelPickerSection: Equatable, Sendable, Identifiable {
    public let group: SessionModelGroup?
    public let models: [SessionModelInfo]
    /// Where a thin divider goes: the index of the first entry that is not the plan's own, in a
    /// group that starts with plan models (the operator's routes follow them). `nil` for no divider.
    public let dividerIndex: Int?
    /// The line the group says in place of rows it cannot offer right now; `nil` while it can.
    public let unavailableSentence: String?

    public var id: String { group?.engine ?? "ungrouped" }

    /// The section as the blocks a list draws: the operator's routes after the plan's own start a
    /// block without a header, so the gap between blocks is the divider. The group's line about an
    /// offer that is not on stands on the first block.
    public var blocks: [ModelPickerBlock] {
        let cut = dividerIndex ?? models.count
        var result = [
            ModelPickerBlock(
                id: id, header: group, groupLabel: group?.label, models: Array(models[..<cut]),
                sentence: unavailableSentence)
        ]
        if cut < models.count {
            result.append(
                ModelPickerBlock(
                    id: id + "-more", header: nil, groupLabel: group?.label, models: Array(models[cut...]),
                    sentence: nil))
        }
        return result
    }
}

/// One run of picker rows under one header, or none for a continuation of the block above.
public struct ModelPickerBlock: Equatable, Sendable, Identifiable {
    public let id: String
    public let header: SessionModelGroup?
    /// The group's own label (`Mistral`), for the spoken form of each row, header shown or not.
    public let groupLabel: String?
    public let models: [SessionModelInfo]
    public let sentence: String?
}

/// Which entries a picker draws under which header, from the server's groups and Mistral offer. The
/// server names and orders the groups and words the rows; nothing here composes a label.
public enum ModelPickerSections {
    /// Partitions `models` into the server's groups in the server's order. An entry whose engine no
    /// group names follows in a section without a header, so it is never lost. Without groups: one
    /// section without a header. A group with no entries is dropped, except the Mistral group while
    /// its plan is not on offer, which stays so its sentence can say why.
    public static func make(
        models: [SessionModelInfo], groups: [SessionModelGroup]?, offer: MistralOffer?
    ) -> [ModelPickerSection] {
        guard let groups, !groups.isEmpty else {
            return models.isEmpty ? [] : [section(nil, models, offer)]
        }
        var sections: [ModelPickerSection] = []
        for group in groups {
            let entries = models.filter { $0.engine == group.engine }
            let waits = group.engine == SessionModelInfo.vibeEngine && offer?.available == false
            if !entries.isEmpty || waits { sections.append(section(group, entries, offer)) }
        }
        let known = Set(groups.map(\.engine))
        let rest = models.filter { !known.contains($0.engine) }
        if !rest.isEmpty { sections.append(section(nil, rest, offer)) }
        return sections
    }

    private static func section(
        _ group: SessionModelGroup?, _ models: [SessionModelInfo], _ offer: MistralOffer?
    ) -> ModelPickerSection {
        let isMistral = group?.engine == SessionModelInfo.vibeEngine
        return ModelPickerSection(
            group: group, models: models, dividerIndex: isMistral ? divider(in: models) : nil,
            unavailableSentence: isMistral ? offerSentence(offer) : nil)
    }

    private static func divider(in models: [SessionModelInfo]) -> Int? {
        guard models.first?.billing == "mistral_plan" else { return nil }
        return models.firstIndex { $0.billing != "mistral_plan" }
    }

    /// Whether `entry` can be picked right now: a Mistral plan model while the plan is not on offer
    /// (signed out, the plan or the guests' share used up) cannot. A server that sends no offer offers it.
    public static func isOffered(_ entry: SessionModelInfo, offer: MistralOffer?) -> Bool {
        entry.billing != "mistral_plan" || offer?.available != false
    }

    /// What the Mistral group says in place of rows it cannot offer; `nil` while on offer.
    public static func offerSentence(
        _ offer: MistralOffer?, now: Date = Date(), timeZone: TimeZone = .current, locale: Locale = .current
    ) -> String? {
        guard let offer, !offer.available else { return nil }
        switch offer.reason {
        case MistralOffer.guestShareUsedUp, MistralOffer.planUsedUp:
            let until: String? = offer.until.flatMap(IsoTimestamp.date(from:)).map {
                " until " + UsageMoment.text($0, now: now, timeZone: timeZone, locale: locale)
            }
            let subject =
                offer.reason == MistralOffer.planUsedUp ? "The Mistral plan’s week" : "The guests’ Mistral share"
            return subject + " is used up" + (until ?? "")
        case "signed_out": return "Mistral is signed out on the VM"
        case "not_installed": return "Mistral is not set up on the VM"
        default: return "Mistral is not available right now"
        }
    }
}

/// An ultra-fast catalogue laid out by who pays, in the server's order.
public struct UltraFastSection: Equatable, Sendable, Identifiable {
    public let group: UltraFastGroup?
    public let models: [UltraFastModelInfo]
    public var id: String { group?.payer ?? "ungrouped" }
}

extension UltraFastCatalog {
    /// An option of a route's model list: the server's name for it with who pays ("Mistral Small 4 · MIS"),
    /// so one model at two providers is told apart; the id without its vendor prefix for a model the
    /// catalogue does not list.
    public func optionLabel(provider: String, model: String) -> String {
        let bare: String = Self.lastComponent(model)
        let entry: UltraFastModelInfo? = models.first { $0.provider == provider && Self.lastComponent($0.id) == bare }
        guard let entry else { return bare }
        guard let tag = entry.payerTag else { return entry.displayName }
        return entry.displayName + " · " + tag
    }

    private static func lastComponent(_ id: String) -> String {
        id.split(separator: "/").last.map(String.init) ?? id
    }

    /// The models grouped by payer in the server's order; a model of a payer no group names follows
    /// without a header. A server that sends no groups: one section without a header.
    public var sections: [UltraFastSection] {
        guard let groups, !groups.isEmpty else {
            return models.isEmpty ? [] : [UltraFastSection(group: nil, models: models)]
        }
        var result: [UltraFastSection] = []
        for group in groups {
            let entries = models.filter { $0.payer == group.payer }
            if !entries.isEmpty { result.append(UltraFastSection(group: group, models: entries)) }
        }
        let known = Set(groups.map(\.payer))
        let rest = models.filter { $0.payer.map { !known.contains($0) } ?? true }
        if !rest.isEmpty { result.append(UltraFastSection(group: nil, models: rest)) }
        return result
    }
}
