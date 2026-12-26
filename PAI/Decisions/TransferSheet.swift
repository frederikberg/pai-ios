import PAIKit
import SwiftUI

/// What the transfer sheet moves.
enum TransferSubject: Identifiable {
    /// A free item, which can move alone, to a session or the slot.
    case item(OpenItem)
    /// A report and its open items, to a session, the slot or nobody.
    case report(DynamicReport)

    var title: String {
        switch self {
        case .item(let item): item.label ?? "Item"
        case .report(let report): report.title
        }
    }

    var owner: OpenItemOwner {
        switch self {
        case .item(let item): item.owner
        case .report(let report): report.owner
        }
    }

    var id: String {
        switch self {
        case .item(let item): item.id
        case .report(let report): report.id
        }
    }

    var thing: GoesAlongThing {
        switch self {
        case .item(let item): .item(item.id)
        case .report(let report): .report(report.id)
        }
    }

    var allowsNobody: Bool {
        if case .report = self { return true }
        return false
    }
}

/// Where a report or a free item moves: New session first, for a report No session, then the
/// namespace's sessions, most recently active first, live ones marked, scheduled ones labelled,
/// closed ones included; where it is now is not among them. One tap moves it, with a toast that
/// undoes it, so nothing asks first; a report put on the next new session raises none, since the bar
/// it is moved from says so.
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
                    row("New session", detail: nil, systemImage: "plus") {
                        move(to: .newSession, named: "your next new session")
                    }
                }
                if subject.allowsNobody && subject.owner.kind != .nobody {
                    row("No session", detail: nil, systemImage: "minus.circle") {
                        move(to: .nobody, named: "no session")
                    }
                }
                ForEach(candidates) { candidate in
                    row(
                        candidate.title, detail: detail(candidate),
                        systemImage: candidate.isLive ? "circle.fill" : "circle"
                    ) {
                        move(to: .session(candidate.id), named: candidate.title)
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
            // What is on the next message leaves it with its answer lines.
            if subject.owner.kind == .new {
                await connection.goesAlong.takeOffWithUndo([subject.thing], to: target, movedTo: name)
                return
            }
            if case .report(let report) = subject, target == .newSession {
                do {
                    try await connection.goesAlong.join(report).value
                } catch {
                    connection.toasts.show(
                        (error as? GoesAlongFailure)?.message ?? "That could not be moved.", kind: .error)
                }
                return
            }
            let store = connection.openItems
            let moved: Bool
            switch subject {
            case .item(let item): moved = await store.transfer(item, to: target)
            case .report(let report): moved = await store.transferReport(id: report.id, to: target)
            }
            guard moved else {
                connection.toasts.show(store.errorMessage ?? "That could not be moved.", kind: .error)
                return
            }
            if target == .newSession { connection.goesAlong.carryFolder(from: subject.owner.sessionId) }
            let undo = ToastMessage.Action(label: "Undo") {
                Task { @MainActor in
                    switch subject {
                    case .item(let item): _ = await store.transfer(item, to: back)
                    case .report(let report): _ = await store.transferReport(id: report.id, to: back)
                    }
                }
            }
            connection.toasts.show("Moved to \(name)", kind: .success, action: undo)
        }
    }
}
