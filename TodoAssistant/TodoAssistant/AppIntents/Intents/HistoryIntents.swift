import Foundation
import AppIntents

// MARK: - UndoIntent

struct UndoIntent: AppIntent, Sendable {
    static let title: LocalizedStringResource = "Undo"
    static let description = IntentDescription("Undoes the last action in Todo Assistant.")

    func perform() async throws -> some ProvidesDialog {
        let store = TodoStore.shared
        guard await store.canUndo else {
            return .result(dialog: IntentDialog("Nothing to undo."))
        }

        try await store.undo()
        let allTasks = try await store.loadTasks()
        await SpotlightIndexer.shared.indexTasks(allTasks)
        NotificationCenter.default.post(name: Notification.Name("TodoAssistant.storeUpdated"), object: nil)

        return .result(dialog: IntentDialog("Undid the last action."))
    }
}

// MARK: - RedoIntent

struct RedoIntent: AppIntent, Sendable {
    static let title: LocalizedStringResource = "Redo"
    static let description = IntentDescription("Redoes the last undone action in Todo Assistant.")

    func perform() async throws -> some ProvidesDialog {
        let store = TodoStore.shared
        guard await store.canRedo else {
            return .result(dialog: IntentDialog("Nothing to redo."))
        }

        try await store.redo()
        let allTasks = try await store.loadTasks()
        await SpotlightIndexer.shared.indexTasks(allTasks)
        NotificationCenter.default.post(name: Notification.Name("TodoAssistant.storeUpdated"), object: nil)

        return .result(dialog: IntentDialog("Redid the action."))
    }
}
