import PAIKit
import SwiftUI

/// The Mistral sign-in the VM holds, as one block shared by every place that shows it: the
/// Settings card, the Vibe-session banner, the model picker's row and the app-wide prompt. What it
/// offers follows the account snapshot alone (`VibeSignInPredicates.actionState`).
///
/// The sign-in link is never body text: it is long, and a button that opens it and one that copies
/// it are both exact by construction. Nothing is pasted back: the link carries the code, and the
/// block waits until the VM reports the sign-in done.
struct VibeSignInBlock: View {
    let store: VibeAccountStore
    let accent: Color
    let textColor: Color

    @State private var copied = false
    @State private var confirmingSignOut = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let account = store.account {
                actions(for: account)
            }
            if let problem = store.actionError ?? store.account?.lastError {
                Text(problem)
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(textColor)
                    .accessibilityIdentifier("vibe-sign-in-error")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func actions(for account: VibeAccount) -> some View {
        switch VibeSignInPredicates.actionState(account: account, busy: store.busy) {
        case .signIn:
            Button("Sign in to Mistral") { Task { await store.startLogin() } }
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .accessibilityIdentifier("vibe-sign-in-start")
        case .starting:
            HStack(spacing: 6) {
                ProgressView()
                Text("Starting sign-in…")
                    .font(PaiTypography.body.font)
                    .foregroundStyle(textColor)
            }
        case .checking:
            HStack(spacing: 6) {
                ProgressView()
                Text(VibeAccountPresenter.checkingText)
                    .font(PaiTypography.body.font)
                    .foregroundStyle(textColor)
            }
            .accessibilityIdentifier("vibe-sign-in-checking")
        case .finishing:
            HStack(spacing: 6) {
                ProgressView()
                Text(VibeAccountPresenter.finishingText)
                    .font(PaiTypography.body.font)
                    .foregroundStyle(textColor)
            }
            .accessibilityIdentifier("vibe-sign-in-finishing")
        case .waiting(let login):
            waiting(login)
        case .signedIn:
            signedIn
        }
    }

    @ViewBuilder
    private func waiting(_ login: VibeLogin) -> some View {
        Text("Open the sign-in page and approve it. This screen continues by itself.")
            .font(PaiTypography.body.font)
            .foregroundStyle(textColor)
        HStack(spacing: 8) {
            if let url = URL(string: login.url) {
                Link(destination: url) {
                    Label("Open sign-in page", systemImage: "arrow.up.forward.app")
                }
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .accessibilityIdentifier("vibe-sign-in-open")
            }
            Button {
                UIPasteboard.general.string = login.url
                copied = true
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    copied = false
                }
            } label: {
                Label(copied ? "Copied" : "Copy link", systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("vibe-sign-in-copy")
        }
        Text(login.userCode)
            .font(.system(.title2, design: .monospaced).weight(.semibold))
            .foregroundStyle(textColor)
            .textSelection(.enabled)
            .accessibilityIdentifier("vibe-sign-in-code")
        Text(VibeSignInPredicates.validityText(login, now: Date()))
            .font(PaiTypography.caption.font)
            .foregroundStyle(textColor)
        HStack(spacing: 6) {
            ProgressView()
            Text("Waiting for approval…")
                .font(PaiTypography.caption.font)
                .foregroundStyle(textColor)
        }
        Button("Cancel") { Task { await store.cancelLogin() } }
            .buttonStyle(.bordered)
            .disabled(store.busy)
            .accessibilityIdentifier("vibe-sign-in-cancel")
    }

    /// Sign out asks twice, inline: signing back in is a whole device flow, and a confirmation
    /// dialog hung on a list row would be torn down with it.
    @ViewBuilder
    private var signedIn: some View {
        if confirmingSignOut {
            HStack(spacing: 8) {
                Button("Sign out of Mistral", role: .destructive) {
                    confirmingSignOut = false
                    Task { await store.logout() }
                }
                .buttonStyle(.bordered)
                .disabled(store.busy)
                .accessibilityIdentifier("vibe-sign-out-confirm")
                Button("Keep signed in") { confirmingSignOut = false }
                    .buttonStyle(.bordered)
            }
        } else {
            Button("Sign out") { confirmingSignOut = true }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("vibe-sign-out")
        }
    }
}

/// The block in a coloured box with a headline: the Vibe-session banner (amber) and the app-wide
/// prompt (red) differ only in tone and words.
struct VibeSignInBanner: View {
    let store: VibeAccountStore
    let headline: String
    let detail: String
    let tone: BannerTone
    let identifier: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.circle")
                    .foregroundStyle(tone.iconColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(headline)
                        .font(PaiTypography.bodyEmphasized.font)
                        .foregroundStyle(tone.titleColor)
                    Text(detail)
                        .font(PaiTypography.caption.font)
                        .foregroundStyle(tone.textColor)
                }
            }
            VibeSignInBlock(store: store, accent: tone.accentColor, textColor: tone.textColor)
        }
        .padding(12)
        .background(tone.background, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(tone.border))
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .accessibilityIdentifier(identifier)
    }
}

/// App-wide, exactly while the agent reports a sign-in that once worked as lost: never before the
/// first sign-in, and not after a deliberate sign-out. Mounted beside `ClaudeAuthBanner`.
struct VibeSignInPrompt: View {
    @Environment(VibeAccountStore.self) private var store

    var body: some View {
        if let account = store.account,
            VibeSignInPredicates.promptShows(account: account, sessionBannerShown: store.sessionBannerShown)
        {
            VibeSignInBanner(
                store: store, headline: VibeAccountPresenter.lostHeadline(account),
                detail: VibeAccountPresenter.lostDetail, tone: .red, identifier: "vibe-sign-in-lost")
        }
    }
}

/// Above the composer of a Vibe session on a Mistral plan route while the sign-in is not ok.
/// The screen decides whether it shows (`VibeSignInPredicates.sessionNeedsSignIn`) and tells the
/// store, so the app-wide prompt stands down meanwhile.
struct VibeSessionSignInBanner: View {
    @Environment(VibeAccountStore.self) private var store

    var body: some View {
        if let account = store.account {
            VibeSignInBanner(
                store: store, headline: VibeAccountPresenter.sessionHeadline(account),
                detail: VibeAccountPresenter.sessionDetail(account), tone: .amber,
                identifier: "vibe-session-sign-in")
        }
    }
}

/// The model pickers' "Mistral: sign in" row, where the Mistral entries would be, while Vibe is
/// installed and not signed in.
struct VibeSignInPickerSection: View {
    @Environment(VibeAccountStore.self) private var store

    var body: some View {
        if VibeSignInPredicates.needsSignIn(store.account) {
            Section("Mistral: sign in") {
                VibeSignInBlock(
                    store: store, accent: PaiPalette.primary500, textColor: PaiPalette.Semantic.textMuted)
            }
            .accessibilityIdentifier("vibe-picker-sign-in")
        }
    }
}
