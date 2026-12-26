import Foundation

/// The session actions of the composer's plus menu. Grant Secret Access opens the menu, so it is
/// reached without scrolling a long one; Stop, Undo send, Send now and Move to background sit
/// further down, in that order. The web's plus menu places them the same way (`MessageInput.tsx`).
///
/// The order and the gating live here, as values, so a unit test proves them on Linux; the menu
/// itself (`ComposerActionMenu`) only draws what ``leading(canGrantSecretAccess:)`` and
/// ``entries(hasSession:offersProcessActions:)`` return.
public enum ComposerSessionAction: String, CaseIterable, Sendable, Equatable {
    case stop
    case undoSend
    case sendNow
    case moveToBackground
    case grantSecretAccess

    /// The actions at the top of the menu.
    /// - Parameter canGrantSecretAccess: the server's own verdict (`Session.secretGrantable`),
    ///   not derived from whether a session exists.
    public static func leading(canGrantSecretAccess: Bool) -> [ComposerSessionAction] {
        canGrantSecretAccess ? [.grantSecretAccess] : []
    }

    /// The actions further down the menu.
    /// - Parameters:
    ///   - hasSession: Every action here acts on a session, so none exists before one does.
    ///   - offersProcessActions: `false` for a pod-resident (ultra-fast) session, which has no
    ///     process to hold a queue or run a command — send now and move to background do not
    ///     apply, and the pod answers `not_applicable` if asked.
    public static func entries(hasSession: Bool, offersProcessActions: Bool) -> [ComposerSessionAction] {
        guard hasSession else { return [] }
        return offersProcessActions ? [.stop, .undoSend, .sendNow, .moveToBackground] : [.stop, .undoSend]
    }

    public var sign: Sign {
        switch self {
        case .stop: .stop
        case .undoSend: .undoSend
        case .sendNow: .sendNow
        case .moveToBackground: .moveToBackground
        case .grantSecretAccess: .grantSecrets
        }
    }

    public var title: String { sign.name }

    public var systemImage: String { sign.symbol }
}

extension SendNowResponse {
    /// The sentence a send-now answer is shown as — the same wording as the web.
    public var toastText: String {
        switch status {
        case .nothingQueued: return "Nothing queued"
        case .sent:
            return stillQueued.isEmpty
                ? "Sent now" : "Claude is holding the message — it will take it as soon as it can"
        case .refused:
            switch reason {
            case .blocked: return "Claude is waiting on a dialog — answer it first"
            case .promptHasDraft: return "Finish or clear the text in the terminal first"
            case .notRunning: return "The session is not running"
            case .paneUnreadable, .none: return "Could not read the terminal — try again"
            }
        case .unavailable: return "The VM agent is too old for this — update it"
        case .notApplicable: return "Not available for this kind of session"
        }
    }
}

extension MoveToBackgroundResponse {
    /// The sentence a move-to-background answer is shown as — the same wording as the web.
    public var toastText: String {
        switch status {
        case .moved: return "Moved to background"
        case .nothingRunning: return "Nothing running in the foreground"
        case .refused: return reason ?? "Claude would not move it to the background"
        case .unavailable: return "The VM agent is too old for this — update it"
        case .notApplicable: return "Not available for this kind of session"
        }
    }
}
