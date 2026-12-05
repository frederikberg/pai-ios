import PAIKit
import SwiftUI

/// What the transfer sheet moves.
enum TransferSubject: Identifiable {
    /// A free item, which can move alone, to a session or the slot.
    case item(OpenItem)
    /// A report and its open items, to a session, the slot or nobody.
    case report(id: String, title: String, owner: OpenItemOwner)

    var title: String {
        switch self {
        case .item(let item): item.label ?? "Item"
        case .report(_, let title, _): title
        }
    }

    var owner: OpenItemOwner {
        switch self {
        case .item(let item): item.owner
        case .report(_, _, let owner): owner
        }
    }

    var id: String {
        switch self {
        case .item(let item): item.id
        case .report(let id, _, _): id
        }
    }

    var allowsNobody: Bool {
        if case .report = self { return true }
        return false
    }
}

/// Where a report or a free item moves: New session first, then the namespace's sessions, most
/// recently active first, live ones marked, scheduled ones labelled, closed ones included; No
/// session last for a report. One tap moves it, with a toast that undoes it, so nothing asks first.
struct TransferSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    let subject: TransferSubject

    private var candidates: [TransferCandidate] {
        let sessions = environment.connection?.sessions.syncedSessions ?? []
        return TransferCandidates.list(sessions: sessions, excluding: subject.owner.sessionId, query: query)
    }

    var body: some View {
        NavigationStack {
            List {
                if subject.owner.kind != .new {
                    row("New session", detail: nil, systemImage: "plus") { move(to: .newSession, named: "New session") }
                }
                ForEach(candidates) { candidate in
                    row(
                        candidate.title, detail: detail(candidate),
                        systemImage: candidate.isLive ? "circle.fill" : "circle"
                    ) {
                        move(to: .session(candidate.id), named: candidate.title)
                    }
                }
                if subject.allowsNobody && subject.owner.kind != .nobody {
                    row("No session", detail: nil, systemImage: "minus.circle") {
                        move(to: .nobody, named: "No session")
                    }
                }
            }
            .searchable(text: $query, prompt: "Search sessions…")
            .navigationTitle("Move \(subject.title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .accessibilityIdentifier("transfer-sheet")
    }

    private func detail(_ candidate: TransferCandidate) -> String? {
        var parts: [String] = []
        if candidate.isScheduled { parts.append("scheduled") }
        parts.append(candidate.isLive ? "live" : "closed")
        return parts.joined(separator: " · ")
    }

    private func row(_ title: String, detail: String?, systemImage: String, action: @escaping () -> Void)
        -> some View
    {
        Button(action: action) {
            HStack {
                Image(systemName: systemImage).font(.caption).frame(width: 18)
                Text(title).lineLimit(1)
                Spacer()
                if let detail {
                    Text(detail).font(PaiTypography.caption.font).foregroundStyle(PaiPalette.Semantic.textMuted)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func move(to target: TransferTarget, named name: String) {
        guard let connection = environment.connection else { return }
        let subject = subject
        let back = TransferTarget.returning(to: subject.owner)
        dismiss()
        Task { @MainActor in
            let store = connection.openItems
            let moved: Bool
            switch subject {
            case .item(let item): moved = await store.transfer(item, to: target)
            case .report(let id, _, _): moved = await store.transferReport(id: id, to: target)
            }
            guard moved else {
                connection.toasts.show(store.errorMessage ?? "That could not be moved.", kind: .error)
                return
            }
            let undo = ToastMessage.Action(label: "Undo") {
                Task { @MainActor in
                    switch subject {
                    case .item(let item): _ = await store.transfer(item, to: back)
                    case .report(let id, _, _): _ = await store.transferReport(id: id, to: back)
                    }
                }
            }
            connection.toasts.show("Moved to \(name)", kind: .success, action: undo)
        }
    }
}
