import PAIKit
import SwiftUI

/// Above a guest's composer on a Mistral session once the guests' shared part of the Mistral week is
/// used up: sending would be refused, so it says so first and offers this chat on a Claude model.
/// The offer is re-read every minute while the banner could appear, since the share can run out
/// while the chat is open.
struct GuestMistralBannerView: View {
    let session: Session
    let live: TranscriptStore.LiveSessionStatus?
    let catalog: SessionModelCatalog
    let startModel: String?
    let refresh: () async -> Void

    @Environment(AppEnvironment.self) private var environment
    @Environment(ToastCenter.self) private var toasts
    @State private var isSwitching = false

    private static let refreshNanos: UInt64 = 60_000_000_000

    private var banner: GuestMistralBanner? {
        GuestMistralBanner.make(
            isGuest: environment.capabilities.isGuest, session: session, live: live, catalog: catalog,
            startModel: startModel)
    }

    var body: some View {
        Group {
            if let banner { content(banner) }
        }
        .task(id: environment.capabilities.isGuest) {
            guard environment.capabilities.isGuest else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: Self.refreshNanos)
                guard !Task.isCancelled else { return }
                await refresh()
            }
        }
    }

    private func content(_ banner: GuestMistralBanner) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(PaiPalette.Semantic.warningText)
            Text(banner.message)
                .font(PaiTypography.caption.font)
                .foregroundStyle(PaiPalette.Semantic.warningText)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let target = banner.switchTarget {
                Button(GuestMistralBanner.switchButton) { Task { await switchToClaude(target) } }
                    .font(PaiTypography.captionEmphasized.font)
                    .disabled(isSwitching)
                    .accessibilityIdentifier("guest-mistral-switch")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(PaiPalette.Semantic.raisedSurface)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("guest-mistral-banner")
    }

    private func switchToClaude(_ target: String) async {
        guard let api = environment.connection?.apiClient, !isSwitching else { return }
        isSwitching = true
        defer { isSwitching = false }
        let store = SessionModelSwitchStore(sessionId: session.id, api: api)
        await store.load()
        let current = SessionModelSwitch.currentAlias(session, live: live)
        switch await store.choose(target, current: current) {
        case .unchanged, .switched:
            await refresh()
        case let .nextLaunch(message):
            toasts.show(message)
            await refresh()
        case .failed:
            toasts.show(store.errorMessage ?? "Couldn't switch to Claude", kind: .error)
        }
    }
}
