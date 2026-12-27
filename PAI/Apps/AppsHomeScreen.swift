import PAIKit
import SwiftUI

/// The screen the app starts on and the navigation stack's root: a greeting, the way into a new
/// session, and every app as a tile, in the person's order. An app opened from here returns here with Back, the sessions included.
struct AppsHomeScreen: View {
    let ask: (StartAsk) -> Void

    @Environment(AppEnvironment.self) private var environment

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
        .paiScreenBackground()
        .navigationTitle("Start")
        .navigationBarTitleDisplayMode(.inline)
        // The greeting is the title; the name stays for the Back button's menu.
        .toolbar(removing: .title)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                NotificationsButton(showsCount: true)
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
    }
}
