import PAIKit
import SwiftUI

/// Settings as a list of pages in two halves: what is yours (everyone has it, a guest included) and,
/// for the owner, Administration. A page opens on a screen of its own, and every card on it carries
/// a tag that says whose settings it holds.
struct SettingsScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.listColumn) private var listColumn: Route?
    @Environment(SettingsStore.self) private var settings
    /// The page a launch argument opens at once; always `nil` in a Release build.
    @State private var fixtureCategory: SettingsCategory?
    @State private var reportingProblem = false
    @Environment(OutboxStore.self) private var outbox

    private var capabilities: Capabilities { environment.connection?.me.capabilities ?? .unknown }

    var body: some View {
        List {
            section("Yours", .yours)
            section("Administration", .administration)
            if environment.capabilities.isGuest { problemSection }
            Section {
                Button("Sign out", role: .destructive) { Task { await environment.signOut() } }
                    .accessibilityIdentifier("sign-out")
            }
        }
        .navigationDestination(item: $fixtureCategory) { SettingsCategoryScreen(category: $0) }
        .paiListBackground()
        .navigationTitle("Settings")
        .task { await openFixtureCategory() }
        .sheet(isPresented: $reportingProblem) { FeedbackSheet(sessionID: "") }
        .task { openFixtureReport() }
        .accessibilityIdentifier("settings-screen")
        .fixtureFact("settingsCategories", categorySummary)
    }

    private var categorySummary: String {
        let listed: [SettingsCategory] = SettingsCategory.allCases.filter { $0.isAvailable(to: capabilities) }
        return listed.map(\.rawValue).joined(separator: ",")
    }

    /// A guest has no session to report from when something is wrong before one exists.
    private var problemSection: some View {
        let reports = outbox.feedbackEntries(for: "")
        let waiting: Bool = reports.contains { $0.state == .queued && $0.attempts > 0 }
        let failed: Bool = reports.contains { $0.state == .failed }
        return Section {
            Button {
                reportingProblem = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "exclamationmark.bubble.fill")
                        .foregroundStyle(PaiPalette.primary400)
                    Text(FeedbackWords.problemTitle).foregroundStyle(PaiPalette.Semantic.textPrimary)
                    Spacer(minLength: 8)
                    if failed {
                        Text("Not sent")
                            .font(PaiTypography.caption.font)
                            .foregroundStyle(PaiPalette.Semantic.errorText)
                    }
                }
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("report-problem")
        } footer: {
            if waiting { Text(FeedbackWords.waiting) }
        }
    }

    private func openFixtureReport() {
        #if DEBUG
            if PaiFixtureLaunch.isEnabled(), let words = PaiFixtureLaunch.requestedProblemReport() {
                environment.connection?.drafts.setDraftText(key: FeedbackWords.draftKey(sessionId: ""), text: words)
                reportingProblem = true
            }
        #endif
    }

    @ViewBuilder
    private func section(_ title: String, _ area: SettingsArea) -> some View {
        let categories = SettingsCategory.listed(in: area, for: capabilities)
        if !categories.isEmpty {
            Section(title) {
                ForEach(categories) { category in
                    link(to: category)
                        .accessibilityIdentifier("settings-open-\(category.rawValue)")
                }
            }
        }
    }

    @ViewBuilder
    private func link(to category: SettingsCategory) -> some View {
        if let listColumn {
            Button {
                environment.router.show(.settingsCategory(category), from: listColumn)
            } label: {
                label(of: category).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .marksOpenBeside(environment.router.path.contains(.settingsCategory(category)))
        } else {
            // A destination link, not a value link: the stack's path is a typed array of
            // routes, so a link carrying any other value highlights and pushes nothing.
            NavigationLink {
                SettingsCategoryScreen(category: category)
            } label: {
                label(of: category)
            }
        }
    }

    private func label(of category: SettingsCategory) -> some View {
        HStack(spacing: 12) {
            CategoryIcon(category: category)
            Text(category.title)
            Spacer(minLength: 8)
            if let value = value(of: category) {
                Text(value)
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.Semantic.textMuted)
            }
        }
    }

    private func value(of category: SettingsCategory) -> String? {
        category.value(
            theme: settings.theme, sleepWindow: environment.sleepMode.window,
            openAlerts: settings.alerts.alerts?.count)
    }

    private func openFixtureCategory() async {
        #if DEBUG
            guard PaiFixtureLaunch.isEnabled(), let name = PaiFixtureLaunch.requestedSettingsCategory(),
                let category = SettingsCategory(rawValue: name)
            else { return }
            if let listColumn {
                environment.router.show(.settingsCategory(category), from: listColumn)
            } else {
                fixtureCategory = category
            }
        #endif
    }
}
