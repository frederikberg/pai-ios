import Foundation

/// The external links a tap opens without asking first: Google Maps, where a route or a place an
/// agent answered with is meant to be followed in one tap, a Komoot tour for the same reason, and
/// the host of the map pages agents publish beside such answers. Everything else asks before leaving the app
/// (`ConfirmedLinkOpening`).
public enum TrustedLinks {
    /// The host the agents' published HTML pages (a restaurant map, a route overview) live on.
    public static let mapPagesHost = "html.frederikberg.net"

    /// Whether `url` opens at once: https, and a Google Maps page (`www.google.<tld>/maps…`,
    /// `maps.google.<tld>`, `maps.app.goo.gl`), a Komoot tour or a page of ``mapPagesHost``. The host is matched
    /// whole, so a host merely starting or ending like one of them is not trusted.
    public static func opensWithoutAsking(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
        if host == mapPagesHost || host == "maps.app.goo.gl" { return true }
        if host == "komoot.com" || host == "www.komoot.com" { return isKomootTour(url) }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        let google: Int? = labels.firstIndex(of: "google")
        guard let google, google <= 1, google + 1 < labels.count else { return false }
        let prefix = labels[..<google]
        let suffix = labels[(google + 1)...]
        // `google.com`, `google.co.uk`: a country suffix of one or two short labels.
        guard (1...2).contains(suffix.count), suffix.allSatisfy({ (2...3).contains($0.count) }) else { return false }
        switch prefix.first {
        case "maps": return true
        case nil, "www":
            let path = url.path(percentEncoded: true)
            return path == "/maps" || path.hasPrefix("/maps/")
        default: return false
        }
    }

    /// A tour's page: `/tour/<id>`, with or without a leading language (`/de-de/tour/<id>`).
    private static func isKomootTour(_ url: URL) -> Bool {
        url.path(percentEncoded: true).wholeMatch(of: #/(?:/[a-z]{2}(?:-[a-z]{2})?)?/tour/[0-9]+(?:/.*)?/#) != nil
    }
}
