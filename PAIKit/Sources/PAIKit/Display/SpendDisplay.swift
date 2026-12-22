import Foundation

/// What a Hermes session's model calls have cost, as the header strip says it: calls with no
/// price are named, never counted as zero. The web's `describeSpend` (`SpendCounter.tsx`) says
/// the same words.
public enum SpendDisplay {
    /// The short label beside the context count, and the sentence behind it.
    public static func describe(_ spend: HermesSpend) -> (label: String, detail: String) {
        let priced = spend.calls - spend.unpricedCalls
        let usd =
            spend.costUsd > 0 && spend.costUsd < 0.01
            ? "<$0.01" : "$" + String(format: "%.2f", spend.costUsd)
        let calls = "\(spend.calls) model call\(spend.calls == 1 ? "" : "s")"
        if priced == 0 {
            return ("no price", "\(calls), none with a known price")
        }
        if spend.unpricedCalls == 0 {
            return (usd, "\(calls) at list price")
        }
        return (
            "\(usd) + unpriced",
            "\(usd) for \(priced) priced of \(calls); \(spend.unpricedCalls) have no known price and are not in the sum"
        )
    }
}
