import Foundation
import AppIntents

// MARK: - DeleteItemIntent

struct DeleteItemIntent: AppIntent, Sendable {
    static let title: LocalizedStringResource = "Delete Item"
    static let description = IntentDescription("Removes a task, subtask, or sub-subtask from Todo Assistant.")

    @Parameter(title: "Item to Delete", requestValueDialog: "Which item would you like to delete?")
    var item: TodoItemEntity

    func perform() async throws -> some ProvidesDialog {
        let store = TodoStore.shared
        let allTasks = try await store.loadTasks()

        // Safety confirmation for items with children
        if item.tier == .task {
            if let task = allTasks.first(where: { $0.id == item.id }), !task.subtasks.isEmpty {
                try await requestConfirmation(
                    dialog: IntentDialog("Task '\(item.title)' has \(task.subtasks.count) subtask(s). Are you sure you want to delete it and all its subtasks?")
                )
            }
        } else if item.tier == .subtask {
            if let parentID = item.parentTaskID,
               let task = allTasks.first(where: { $0.id == parentID }),
               let sub = task.subtasks.first(where: { $0.id == item.id }),
               !sub.subsubtasks.isEmpty {
                try await requestConfirmation(
                    dialog: IntentDialog("Subtask '\(item.title)' has \(sub.subsubtasks.count) sub-subtask(s). Are you sure you want to delete it and its sub-subtasks?")
                )
            }
        }

        // Execute deletion
        switch item.tier {
        case .task:
            try await store.deleteTask(taskID: item.id)

        case .subtask:
            guard let parentID = item.parentTaskID else {
                throw TodoError.taskNotFound(item.id)
            }
            try await store.deleteSubtask(taskID: parentID, subtaskID: item.id)

        case .subsubtask:
            guard let parentID = item.parentTaskID, let subID = item.parentSubtaskID else {
                throw TodoError.taskNotFound(item.id)
            }
            try await store.deleteSubSubtask(taskID: parentID, subtaskID: subID, subsubtaskID: item.id)
        }

        // Remove from Spotlight index
        await SpotlightIndexer.shared.deleteItems(identifiers: [item.id.uuidString])
        NotificationCenter.default.post(name: Notification.Name("TodoAssistant.storeUpdated"), object: nil)

        return .result(dialog: IntentDialog("Deleted \(item.tier.rawValue) '\(item.title)'."))
    }
}
