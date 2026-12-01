import Foundation

/// The words the subagent bar speaks, one rule per fact: when a message reaches the agent, what
/// Stop does, and how far a listed row got. Everything is chosen from what `GET …/subagent-controls`
/// said; the bar derives nothing else.
public enum SubagentBarPresenter {
    /// What Send does, by when a message sent now lands. `nil` when the backend names no moment.
    public static func sendHint(for lands: SubagentMessageLands?) -> String? {
        switch lands {
        case .nextToolRound: "Send reaches it after its current step, while it keeps working."
        case .endOfTurn: "Send reaches it only when it finishes what it is doing now."
        case .now: "It is not working: Send wakes it with your message."
        case .unrecognized, nil: nil
        }
    }

    /// What Stop does; with text typed it is Stop & send.
    public static func stopHint(hasText: Bool) -> String {
        hasText
            ? "Stop & send ends what it is doing now; it keeps everything and continues with your message."
            : "Stop ends what it is doing now; it keeps everything, and a message later resumes it."
    }

    /// The line beside End agent, which stops a foreground agent for good.
    public static func endHint(confirming: Bool, label: String) -> String {
        confirming
            ? "End \(label) for good? Its conversation goes on without it."
            : "End agent stops it for good; its conversation then goes on without it."
    }

    public static func endTitle(confirming: Bool, ending: Bool) -> String {
        if ending { return "Ending…" }
        return confirming ? "End for good" : "End agent"
    }

    public static func stopTitle(hasText: Bool) -> String { hasText ? "Stop & send" : "Stop" }

    public static func stateLabel(_ state: SubagentNudge.Delivery) -> String {
        switch state {
        case .queued: "Queued"
        case .stopped: "Stopped"
        case .relayed: "Passed on"
        case .delivered: "Delivered"
        case .failed: "Failed"
        case .withdrawn: "Withdrawn"
        case .unrecognized(let raw): raw.capitalized
        }
    }

    /// Whether the row reads as finished successfully: a delivered message, or a stop with no
    /// message left to pass on.
    public static func isDone(_ nudge: SubagentNudge) -> Bool {
        nudge.state == .delivered || (nudge.state == .stopped && nudge.text.isEmpty)
    }

    /// When a passed-on message reaches the agent, said after it while it waits.
    public static func waitingNote(for nudge: SubagentNudge) -> String? {
        guard nudge.state == .relayed else { return nil }
        switch nudge.lands {
        case .nextToolRound: return "reaches it after its current step"
        case .endOfTurn: return "reaches it when it finishes what it is doing"
        case .now: return "reaches it as it wakes"
        case .unrecognized, nil: return nil
        }
    }

    /// The text of a row with what happened to it: the words (an interrupt without any reads "no
    /// message"), then the wait, the failure's reason and the conversation's rewording.
    public static func detail(for nudge: SubagentNudge) -> String {
        var line = nudge.text.isEmpty ? "no message" : nudge.text
        if let note = waitingNote(for: nudge) { line += " — \(note)" }
        if nudge.state == .failed, let error = nudge.error, !error.isEmpty { line += " — \(error)" }
        if nudge.reworded { line += " (the conversation reworded it)" }
        return line
    }
}
