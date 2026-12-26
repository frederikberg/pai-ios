import PAIKit
import SwiftUI
import UIKit

/// The kind of device, which never changes while the app runs. Everything the iPad layout does is
/// behind it, a phone in landscape included, whose size class some models report as wide.
@MainActor
enum DeviceKind {
    static let isPad: Bool = UIDevice.current.userInterfaceIdiom == .pad

    /// The least width that holds a list beside a page, and a sheet as a card of its own.
    static let wideWindow: CGFloat = 700

    /// An iPad window wide enough for that, asked by what is presented over the screens: inside a
    /// sheet the size class describes the sheet.
    static var hasWideWindow: Bool {
        guard isPad else { return false }
        let scenes: [UIWindowScene] = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return (scenes.first?.coordinateSpace.bounds.width ?? 0) >= wideWindow
    }
}

extension EnvironmentValues {
    /// The list a wide window's list column shows, for the screens in that column and the sheets
    /// they present; `nil` everywhere else. What a row there opens goes beside it
    /// (`Router.show(_:from:)`).
    @Entry var listColumn: Route?
    /// The list column stands beside this screen and carries the Apps button and the bell.
    @Entry var isListBeside: Bool = false
    /// The width a page has on an iPad, its margins included.
    @Entry var pageWidth: CGFloat?
}

extension Route {
    /// The widest a screen's rows or text get on an iPad; `nil` for a screen that uses the whole
    /// width itself: a transcript (which caps its own rows), a terminal, a report's page, a
    /// browser, an ARC table.
    fileprivate var widthCap: Double? {
        switch self {
        case .session, .trainer, .terminal, .report, .browser, .arcSpec, .arcReport: nil
        case .sessions, .notes, .reports, .notifications, .schedulerList, .arcSpecList, .browserList, .settings: nil
        case .apps: ReadableWidth.tiles
        default: ReadableWidth.page
        }
    }
}

/// Centres a page in a wide window. The margin is safe area, so a list still scrolls under a touch
/// anywhere across the window and a background still reaches its edges.
private struct ReadablePage: ViewModifier {
    let cap: Double?
    @Environment(\.pageWidth) private var pageWidth: CGFloat?

    private var margin: CGFloat {
        guard let cap, let pageWidth else { return 0 }
        return CGFloat(ReadableWidth.margin(in: Double(pageWidth), cap: cap))
    }

    func body(content: Content) -> some View {
        if DeviceKind.isPad {
            content
                .safeAreaPadding(.horizontal, margin)
                // One ground under every screen, beside the list column's.
                .scrollContentBackground(.hidden)
                .paiScreenBackground()
        } else {
            content
        }
    }
}

/// Marks the row of what is open beside the list column.
private struct OpenBesideRow: ViewModifier {
    let isOpen: Bool
    @Environment(\.listColumn) private var listColumn: Route?

    func body(content: Content) -> some View {
        if listColumn != nil {
            content
                .listRowBackground(isOpen ? PaiPalette.Semantic.accentBackground : nil)
                .accessibilityAddTraits(isOpen ? .isSelected : [])
        } else {
            content
        }
    }
}

extension View {
    /// A screen of the navigation stack at the width it reads well in.
    func readablePage(_ route: Route) -> some View { modifier(ReadablePage(cap: route.widthCap)) }

    /// A page some screen pushes itself, without a route.
    func readablePage() -> some View { modifier(ReadablePage(cap: ReadableWidth.page)) }

    /// A bar or a panel no wider than `cap` on an iPad, centred.
    @ViewBuilder func readableColumn(_ cap: Double = ReadableWidth.transcript) -> some View {
        if DeviceKind.isPad {
            frame(maxWidth: CGFloat(cap)).frame(maxWidth: .infinity)
        } else {
            self
        }
    }

    /// The heights a sheet offers. In a wide window it is a card in the middle instead, where a
    /// part-height sheet would lie see-through along the bottom edge and cut its content off.
    @ViewBuilder func sheetHeights(_ heights: Set<PresentationDetent>) -> some View {
        if DeviceKind.hasWideWindow { self } else { presentationDetents(heights) }
    }

    /// The rows of a plain list on an iPad, on the screen's ground instead of a black of their own.
    @ViewBuilder func padRowGround() -> some View {
        if DeviceKind.isPad { listRowBackground(Color.clear) } else { self }
    }

    func marksOpenBeside(_ isOpen: Bool) -> some View { modifier(OpenBesideRow(isOpen: isOpen)) }
}

/// The detail column while nothing is picked in the list.
struct NothingPickedView: View {
    let list: Route

    private var words: (title: String, symbol: String) {
        switch list {
        case .notes: ("Pick a note", Sign.notes.symbol)
        case .reports: ("Pick a report", "doc.richtext")
        case .notifications: ("Pick a notification", "bell")
        case .settings: ("Pick a page", Sign.settings.symbol)
        case .schedulerList: ("Pick a task", "clock.badge.checkmark")
        case .arcSpecList: ("Pick a spec", "shippingbox")
        case .browserList: ("Pick a browser session", "globe")
        default: ("Pick a session", Sign.session.symbol)
        }
    }

    private var hint: String {
        list == .sessions ? "Or start a new one with the plus above the list." : "It opens here, beside the list."
    }

    var body: some View {
        ContentUnavailableView(words.title, systemImage: words.symbol, description: Text(hint))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("nothing-picked")
    }
}

/// The Apps list as the list column beside an app that has no list of its own.
struct AppsColumn: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        let apps: AppOrder.Arranged = environment.arrangedApps
        List {
            Section { rows(apps.pinned) }.listSectionSeparator(.hidden, edges: .top)
            if !apps.more.isEmpty {
                Section(apps.pinned.isEmpty ? "" : "More") { rows(apps.more) }
                    .listSectionSeparator(.hidden, edges: .top)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .paiScreenBackground()
        .navigationTitle("Apps")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    environment.router.surface(.settings)
                } label: {
                    Image(systemName: Sign.settings.symbol)
                }
                .accessibilityLabel("Settings")
                .accessibilityIdentifier("open-settings")
            }
        }
        .accessibilityIdentifier("apps-column")
    }

    private func rows(_ entries: [AppEntry]) -> some View {
        ForEach(entries) { (entry: AppEntry) in
            Button {
                environment.open(entry)
            } label: {
                row(entry)
            }
            .buttonStyle(.plain)
            .marksOpenBeside(entry.id == environment.currentAppID)
            .accessibilityIdentifier("apps-column-\(entry.id)")
        }
    }

    private func row(_ entry: AppEntry) -> some View {
        HStack(spacing: 12) {
            Image(systemName: entry.systemImage)
                .foregroundStyle(PaiPalette.primary400)
                .frame(width: 28)
            Text(entry.title).foregroundStyle(PaiPalette.Semantic.textPrimary)
            Spacer(minLength: 8)
            Text(AppCount.detail(entry, in: environment.connection))
                .font(PaiTypography.caption.font)
                .foregroundStyle(PaiPalette.Semantic.textMuted)
        }
        .frame(minHeight: 36)
        .contentShape(Rectangle())
    }
}

/// The app's entries in an iPad's menu bar and their keys on a hardware keyboard.
struct PaiCommands: Commands {
    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Session") { PaiCommands.show(.createSession) }.keyboardShortcut("n")
            Button("New Todo") { PaiCommands.newTodo() }.keyboardShortcut("n", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { PaiCommands.show(.settings) }.keyboardShortcut(",")
        }
    }

    /// Nothing while the app is behind its sign-in, or while a sheet is up, whose half-made input
    /// the screen behind it must not pull away.
    @MainActor
    private static var isFree: Bool {
        AppEnvironment.shared.router.gate == .ready && !OverlayDismissal.isPresenting
    }

    @MainActor
    private static func show(_ route: Route) {
        if isFree { AppEnvironment.shared.router.surface(route) }
    }

    @MainActor
    private static func newTodo() {
        if isFree { DeepLinkInbox.shared.receive(.newTodo) }
    }
}
