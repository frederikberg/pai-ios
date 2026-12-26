import PAIKit
import SwiftUI

/// Opens a link into the backend's own Browser or Reports app as its native screen (see
/// ``BrowserLink``, ``ReportLink``),
/// opens Google Maps, a Komoot tour and the agents' map pages at once (``TrustedLinks``),
/// and asks before leaving the app for any other `http`/`https` link — a touchscreen tap can land on a link
/// by accident where a mouse click rarely does, so an https link gets the same confirmation
/// style a note-to-note wikilink already has in ``NoteBodyView``, rather than opening immediately.
///
/// `onTagLink` receives a note's drawn `#tag` (``NoteInlineTags``) when it is tapped.
///
/// `onNoteLink` lets a caller keep its own handling for an in-app note deep link — confirmed here
/// too, with its own wording, before the closure runs. A link to a heading of the page it is read
/// on (`NoteLinkTarget.id` empty) is a scroll, not a navigation, so it runs the closure at once.
/// Passed `nil`, a note link falls through to `.systemAction` exactly like any other URL that is
/// not `http`/`https`.
struct ConfirmedLinkOpening: ViewModifier {
    var onNoteLink: ((NoteLinkTarget) -> Void)?
    var onTagLink: ((String) -> Void)?

    @State private var pendingNoteLink: NoteLinkTarget?
    @State private var pendingExternalURL: URL?

    func body(content: Content) -> some View {
        content
            .environment(
                \.openURL,
                OpenURLAction { url in
                    if let link = BrowserLink.parse(url, backendHost: AppEnvironment.shared.backendHost),
                        AppEnvironment.shared.router.gate == .ready
                    {
                        // The agent's handover link opens the live view in the app, not Safari.
                        // Surfaced rather than pushed: a link tapped twice must not stack two.
                        switch link {
                        case .list: AppEnvironment.shared.router.surface(.browserList)
                        case .session(let name): AppEnvironment.shared.router.surface(.browser(name: name))
                        }
                        return .handled
                    }
                    if let link = ReportLink.parse(url, backendHost: AppEnvironment.shared.backendHost),
                        AppEnvironment.shared.router.gate == .ready
                    {
                        // A report an agent linked in its reply opens on top of the session it was
                        // tapped in, so Back returns there. Surfaced, not pushed, like the browser.
                        switch link {
                        case .list: AppEnvironment.shared.router.surface(.reports)
                        case .report(let id): AppEnvironment.shared.router.surface(.report(id: id))
                        }
                        return .handled
                    }
                    // A drawn note tag never leaves the app: it filters the list or does nothing.
                    if let tag = NoteInlineTags.tag(from: url) {
                        onTagLink?(tag)
                        return .handled
                    }
                    if let onNoteLink, let target = NoteLinkTarget.parse(url) {
                        if target.id.isEmpty {
                            onNoteLink(target)
                        } else {
                            pendingNoteLink = target
                        }
                        return .handled
                    }
                    // Any other page of the app's own backend (a session, a note from a
                    // transcript) opens here, through the inbox a link from another app uses.
                    if let link = DeepLink.from(inAppURL: url, backendHost: AppEnvironment.shared.backendHost) {
                        DeepLinkInbox.shared.receive(link)
                        return .handled
                    }
                    guard url.scheme == "http" || url.scheme == "https" else { return .systemAction }
                    // A route or a map an agent answered with is followed in one tap.
                    if TrustedLinks.opensWithoutAsking(url) { return .systemAction }
                    pendingExternalURL = url
                    return .handled
                }
            )
            .confirmationDialog(
                "Open this note?",
                isPresented: Binding(get: { pendingNoteLink != nil }, set: { if !$0 { pendingNoteLink = nil } }),
                titleVisibility: .visible
            ) {
                Button("Open") {
                    if let target = pendingNoteLink { onNoteLink?(target) }
                    pendingNoteLink = nil
                }
                Button("Cancel", role: .cancel) { pendingNoteLink = nil }
            }
            .confirmationDialog(
                "Open this link?",
                isPresented: Binding(
                    get: { pendingExternalURL != nil }, set: { if !$0 { pendingExternalURL = nil } }),
                titleVisibility: .visible
            ) {
                Button("Open") {
                    if let url = pendingExternalURL { UIApplication.shared.open(url) }
                    pendingExternalURL = nil
                }
                Button("Cancel", role: .cancel) { pendingExternalURL = nil }
            }
    }
}

extension View {
    /// See ``ConfirmedLinkOpening``.
    func confirmingExternalLinks(
        onNoteLink: ((NoteLinkTarget) -> Void)? = nil, onTagLink: ((String) -> Void)? = nil
    ) -> some View {
        modifier(ConfirmedLinkOpening(onNoteLink: onNoteLink, onTagLink: onTagLink))
    }
}
