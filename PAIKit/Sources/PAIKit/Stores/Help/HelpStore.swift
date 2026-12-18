import Foundation
import Observation

/// The narrow slice of `PaiApiClient` this store needs.
public protocol HelpApiClient: Sendable {
    func getHelp() async throws -> HelpDocument
}

extension PaiApiClient: HelpApiClient {}

/// The words of the welcome guide and the Help page, and whether the guide is on screen.
///
/// The guide opens by itself once per signed-in person on this phone: ``offerGuide(to:)`` shows
/// it unless that identity dismissed it here, and only once the words loaded with at least one
/// step, so a failed load shows nothing and remembers nothing. ``dismissGuide(identity:)``
/// remembers the dismissal; Settings → Help shows it again with ``showGuide()``.
@MainActor
@Observable
public final class HelpStore {
    public private(set) var document: HelpDocument?
    public private(set) var loadError: String?
    /// Whether the guide is presented.
    public var isGuideShowing = false

    @ObservationIgnored private let api: HelpApiClient
    @ObservationIgnored private let storage: SettingsKeyValueStore?
    @ObservationIgnored private var inFlight: Task<HelpDocument?, Never>?

    /// `storage` keeps the dismissals; `nil` keeps nothing, so the guide is offered on every launch.
    public init(api: HelpApiClient, storage: SettingsKeyValueStore?) {
        self.api = api
        self.storage = storage
    }

    private static func seenKey(_ identity: String) -> String { "help.guideSeen.\(identity)" }

    /// Whether `identity` dismissed the guide on this phone.
    public func guideSeen(by identity: String) -> Bool {
        storage?.data(forKey: Self.seenKey(identity)) != nil
    }

    /// Loads the words once; a failed load is tried again on the next call, and a call made while
    /// one is in flight waits for it.
    @discardableResult
    public func load() async -> HelpDocument? {
        if let document { return document }
        if let inFlight { return await inFlight.value }
        let task = Task { () -> HelpDocument? in
            do {
                let loaded = try await api.getHelp()
                document = loaded
                loadError = nil
                return loaded
            } catch {
                loadError = (error as? PaiError)?.userMessage ?? error.localizedDescription
                return nil
            }
        }
        inFlight = task
        let result = await task.value
        inFlight = nil
        return result
    }

    /// Shows the guide to `identity` unless they dismissed it on this phone. `holdingBack` is asked
    /// once the words are loaded, since a link can arrive while they load: when it says yes the
    /// guide stays away and nothing is remembered, so the next start offers it again.
    public func offerGuide(to identity: String, holdingBack: @MainActor () -> Bool = { false }) async {
        guard !guideSeen(by: identity) else { return }
        guard let loaded = await load(), !loaded.guide.isEmpty, !holdingBack() else { return }
        isGuideShowing = true
    }

    public func showGuide() {
        isGuideShowing = true
    }

    /// Closes the guide and remembers for `identity` that it was seen.
    public func dismissGuide(identity: String?) {
        isGuideShowing = false
        guard let identity else { return }
        storage?.setData(Data([1]), forKey: Self.seenKey(identity))
    }

    /// The entries this person has here: one about an app is kept only when the app list offers
    /// them that app, so Help never explains an app they cannot open on this phone.
    public static func entries(_ entries: [HelpEntry], for capabilities: Capabilities) -> [HelpEntry] {
        entries.filter { entry in
            guard let app = entry.app else { return true }
            return AppRegistry.all.contains { $0.id == app && $0.isAvailable(capabilities) }
        }
    }

    /// The Help page's sections with ``entries(_:for:)`` applied, a section left empty dropped.
    public static func sections(_ sections: [HelpSection], for capabilities: Capabilities) -> [HelpSection] {
        sections.compactMap { section in
            let kept = entries(section.entries, for: capabilities)
            return kept.isEmpty
                ? nil : HelpSection(id: section.id, title: section.title, lead: section.lead, entries: kept)
        }
    }
}
