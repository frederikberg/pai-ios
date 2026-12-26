import PAIKit
import SwiftUI

/// What a change did, said in a toast with Undo, the web's `submit(ops, {toast})`: Undo takes
/// the change back through `TodosStore.undo`, whether it already reached the server or still
/// waits on the phone, and says how that went.
@MainActor
enum TodoUndoToast {
    /// Long enough to notice a slip and reach the button, as the web's toast stays until it is
    /// closed.
    static let lifetimeNanos: UInt64 = 8_000_000_000

    /// Returns the toast's id, for a screen that replaces it with its next one. `undone` runs
    /// once a change has been taken back.
    @discardableResult
    static func show(
        _ text: String, changeId: String, store: TodosStore, toasts: ToastCenter,
        undone: (@Sendable @MainActor () async -> Void)? = nil
    ) -> UUID {
        let action = ToastMessage.Action(label: "Undo") {
            undo(changeId, store: store, toasts: toasts, undone: undone)
        }
        #if DEBUG
            FixtureFacts.shared.record("todosUndoToast", "shown")
        #endif
        return toasts.show(text, kind: .info, action: action, lifetimeNanos: lifetimeNanos)
    }

    /// Takes a change back and says how that went.
    static func undo(
        _ changeId: String, store: TodosStore, toasts: ToastCenter,
        undone: (@Sendable @MainActor () async -> Void)? = nil
    ) {
        Task { @MainActor in
            let outcome = await store.undo(changeId: changeId)
            if outcome == .undone { await undone?() }
            guard let message = outcome.message else { return }
            toasts.show(message, kind: outcome == .undone ? .info : .error)
        }
    }

    /// A press on a todo's circle (`TodosStore.pressTick`); a tick says so with Undo, and a
    /// repeating todo's tick taken back during the grace is undone, which says how that went.
    @discardableResult
    static func press(_ todo: Todo, store: TodosStore, toasts: ToastCenter) -> TodoTickPress? {
        let press = store.pressTick(todoId: todo.id)
        switch press {
        case .done(let changeId):
            show("Completed \u{201C}\(todo.title)\u{201D}", changeId: changeId, store: store, toasts: toasts)
        case .undo(let changeId):
            undo(changeId, store: store, toasts: toasts)
        case .reopened, nil:
            break
        }
        return press
    }
}
