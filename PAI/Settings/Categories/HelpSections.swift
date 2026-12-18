import PAIKit
import SwiftUI

/// Settings → Help: the way back into the welcome guide, then what every part of PAI is, as the
/// server words it for this person, each entry with the symbol it has on this phone.
struct HelpSections: View {
    @Environment(AppEnvironment.self) private var environment

    private var help: HelpStore? { environment.connection?.help }
    private var capabilities: Capabilities { environment.connection?.me.capabilities ?? .unknown }

    var body: some View {
        if let help {
            ScopedSection(title: "Welcome guide", scope: .thisDevice) {
                Button("Show the welcome guide") { help.showGuide() }
                    .disabled(help.document?.guide.isEmpty ?? true)
                    .accessibilityIdentifier("help-show-guide")
                    .task { await help.load() }
            }
            content(help)
        }
    }

    @ViewBuilder
    private func content(_ help: HelpStore) -> some View {
        if let document = help.document {
            ForEach(HelpStore.sections(document.sections, for: capabilities)) { section in
                Section {
                    Text(section.lead)
                        .font(PaiTypography.caption.font)
                        .foregroundStyle(PaiPalette.Semantic.textMuted)
                    ForEach(section.entries) { entry in
                        HelpEntryRow(entry: entry)
                    }
                } header: {
                    Text(section.title)
                }
            }
        } else if let error = help.loadError {
            Section {
                Text("Help could not be loaded: \(error)")
                    .foregroundStyle(PaiPalette.Semantic.errorText)
                Button("Try again") { Task { await help.load() } }
            }
        } else {
            Section { ProgressView() }
        }
    }
}
