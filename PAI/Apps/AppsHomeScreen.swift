import PAIKit
import SwiftUI

/// The screen the app starts on and the navigation stack's root: a greeting, the way into a new
/// session, and every app as a tile, in the person's order. An app opened from here returns here with Back, the sessions included.
struct AppsHomeScreen: View {
    let ask: (StartAsk) -> Void

    @Environment(AppEnvironment.self) private var environment
    /// Read here because a bar item is not told the accessibility sizes. At those the system's badge
    /// grows with the text until it covers the bell, so the icon's dot stands in for the number.
    @Environment(\.dynamicTypeSize) private var typeSize: DynamicTypeSize

    /// The conversation that waits for the person, when one does.
    private var waitingConversation: WaitingConversation? {
        guard let connection = environment.connection else { return nil }
        guard environment.arrangedApps.all.contains(where: { $0.id == AppRegistry.sessionsID }) else { return nil }
        return WaitingConversationRule.first(sessions: connection.sessions.syncedSessions)
    }

    var body: some View {
        let apps = environment.arrangedApps
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                StartHeader(ask: ask)
                // The bell above says how many are unread.
                AppTileGrid(
                    apps: apps, identifierPrefix: "apps-tile", withoutBadge: AppRegistry.notificationsID
                ) { environment.open($0) }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        // The conversation that waits is pinned above the bottom edge, as on Android: under
        // fifteen tiles it would sit below the fold otherwise. The ground is opaque because
        // the tiles scroll behind it, and the inset keeps the tile block's width on an iPad.
        .safeAreaInset(edge: .bottom) {
            if let waiting = waitingConversation {
                WaitingConversationCard(conversation: waiting) {
                    environment.router.openSession(id: waiting.sessionId, messageID: nil)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(PaiPalette.Semantic.screenBackground)
            }
        }
        .paiScreenBackground()
        .navigationTitle("Start")
        .navigationBarTitleDisplayMode(.inline)
        // The greeting is the title; the name stays for the Back button's menu.
        .toolbar(removing: .title)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                NotificationsButton(showsCount: !typeSize.isAccessibilitySize)
                Button {
                    environment.router.push(.settings)
                } label: {
                    Image(systemName: Sign.settings.symbol)
                }
                .accessibilityLabel("Settings")
                .accessibilityIdentifier("open-settings")
            }
        }
        .accessibilityIdentifier("apps-home")
        .fixtureFact("appsPinned", apps.pinned.map(\.id).joined(separator: ","))
        .fixtureFact("appsMore", apps.more.map(\.id).joined(separator: ","))
        // What the tiles and the card show is read again on every appearance — a plain Task,
        // so leaving the screen does not cancel the read. The app coming to the front over
        // this screen re-reads from RootView; the gate in the environment merges the two.
        .onAppear {
            Task { await environment.refreshStartStatus() }
        }
    }
}

/// The conversation that waits for the person, as a card pinned above the bottom edge: its
/// question, a "Waiting on you" line with the session's title, and a tap that opens the session.
/// The question mark sign in front is the one Android's card wears.
struct WaitingConversationCard: View {
    let conversation: WaitingConversation
    let open: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize: DynamicTypeSize

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Image(systemName: Sign.question.filled)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Sign.question.hue.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text(conversation.question)
                        .font(PaiTypography.bodyEmphasized.font)
                        .foregroundStyle(PaiPalette.Semantic.textPrimary)
                        .lineLimit(2)
                    Text("Waiting on you · \(conversation.title)")
                        .font(PaiTypography.caption.font)
                        .foregroundStyle(PaiPalette.Semantic.warningText)
                        .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                }
                Spacer()
                Image(systemName: Sign.goTo.symbol)
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.Semantic.textFaint)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(PaiPalette.Semantic.raisedSurface)
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(PaiPalette.Semantic.warningBackground, lineWidth: 1.5)
            )
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .contentShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("waiting-conversation")
    }
}
