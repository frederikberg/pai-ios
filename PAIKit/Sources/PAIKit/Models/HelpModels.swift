import Foundation

/// `GET /api/help?client=ios`: the welcome guide and the Help page as the server serves them to the
/// person signed in. The words are the server's, the same on every client; pai-cloud
/// `docs/architecture/help.md` is the contract.
public struct HelpDocument: Codable, Sendable, Equatable {
    public let guide: [HelpGuideStep]
    public let sections: [HelpSection]

    public init(guide: [HelpGuideStep], sections: [HelpSection]) {
        self.guide = guide
        self.sections = sections
    }
}

/// One card of the welcome guide; its entries are drawn as a small legend under the text.
public struct HelpGuideStep: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let text: String
    public let symbol: String?
    public let entries: [HelpEntry]

    public init(id: String, title: String, text: String, symbol: String?, entries: [HelpEntry]) {
        self.id = id
        self.title = title
        self.text = text
        self.symbol = symbol
        self.entries = entries
    }
}

/// One part of the Help page.
public struct HelpSection: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let lead: String
    public let entries: [HelpEntry]

    public init(id: String, title: String, lead: String, entries: [HelpEntry]) {
        self.id = id
        self.title = title
        self.lead = lead
        self.entries = entries
    }
}

/// One thing a person meets on screen, and what it is.
public struct HelpEntry: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let text: String
    /// A glyph name the app maps to the symbol it draws for that thing; `nil` draws none, and so
    /// does a name this build does not know.
    public let symbol: String?
    /// The app the entry is about, by its `AppRegistry` id: left out for a person without it.
    public let app: String?

    public init(id: String, name: String, text: String, symbol: String?, app: String?) {
        self.id = id
        self.name = name
        self.text = text
        self.symbol = symbol
        self.app = app
    }
}
