import Foundation
import AppIntents
import SwiftUI

// MARK: - UpdateItemDescriptionIntent

struct UpdateItemDescriptionIntent: AppIntent, Sendable {
    static let title: LocalizedStringResource = "Update Item Description"
    static let description = IntentDescription("Updates the description of a task, subtask, or sub-subtask.")

    @Parameter(title: "Item", requestValueDialog: "Which item would you like to update?")
    var item: TodoItemEntity

    @Parameter(title: "New Description", requestValueDialog: "What is the new description?")
    var newDescription: String

    func perform() async throws -> some ProvidesDialog {
        let clean = newDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            return .result(dialog: IntentDialog("Updated description cannot be empty."))
        }

        let store = TodoStore.shared
        switch item.tier {
        case .task:
            try await store.updateTask(taskID: item.id, newDescription: clean)

        case .subtask:
            guard let parentTaskID = item.parentTaskID else {
                throw TodoError.taskNotFound(item.id)
            }
            try await store.updateSubtask(taskID: parentTaskID, subtaskID: item.id, newDescription: clean)

        case .subsubtask:
            guard let parentTaskID = item.parentTaskID, let parentSubtaskID = item.parentSubtaskID else {
                throw TodoError.taskNotFound(item.id)
            }
            try await store.updateSubSubtask(
                taskID: parentTaskID,
                subtaskID: parentSubtaskID,
                subsubtaskID: item.id,
                newDescription: clean
            )
        }

        let allTasks = try await store.loadTasks()
        await SpotlightIndexer.shared.indexTasks(allTasks)
        NotificationCenter.default.post(name: Notification.Name("TodoAssistant.storeUpdated"), object: nil)

        return .result(dialog: IntentDialog("Updated \(item.tier.rawValue) to '\(clean)'."))
    }
}

// MARK: - SetItemStatusIntent

struct SetItemStatusIntent: AppIntent, Sendable {
    static let title: LocalizedStringResource = "Set Item Status"
    static let description = IntentDescription("Sets the status of a task, subtask, or sub-subtask.")

    @Parameter(title: "Item", requestValueDialog: "Which item would you like to update?")
    var item: TodoItemEntity

    @Parameter(title: "Status", requestValueDialog: "What should the new status be?")
    var status: TaskStatusAppEnum

    func perform() async throws -> some ProvidesDialog {
        let store = TodoStore.shared
        let modelStatus = status.toModelStatus

        switch item.tier {
        case .task:
            try await store.setTaskStatus(taskID: item.id, status: modelStatus)

        case .subtask:
            guard let parentTaskID = item.parentTaskID else {
                throw TodoError.taskNotFound(item.id)
            }
            try await store.setSubtaskStatus(taskID: parentTaskID, subtaskID: item.id, status: modelStatus)

        case .subsubtask:
            guard let parentTaskID = item.parentTaskID, let parentSubtaskID = item.parentSubtaskID else {
                throw TodoError.taskNotFound(item.id)
            }
            try await store.setSubSubtaskStatus(
                taskID: parentTaskID,
                subtaskID: parentSubtaskID,
                subsubtaskID: item.id,
                status: modelStatus
            )
        }

        let allTasks = try await store.loadTasks()
        await SpotlightIndexer.shared.indexTasks(allTasks)
        NotificationCenter.default.post(name: Notification.Name("TodoAssistant.storeUpdated"), object: nil)

        return .result(dialog: IntentDialog("Marked \(item.tier.rawValue) '\(item.title)' as \(status.rawValue)."))
    }
}

// MARK: - CompleteItemIntent

struct CompleteItemIntent: AppIntent, Sendable {
    static let title: LocalizedStringResource = "Complete Item"
    static let description = IntentDescription("Marks a task, subtask, or sub-subtask as completed.")

    @Parameter(title: "Item", requestValueDialog: "Which item would you like to mark completed?")
    var item: TodoItemEntity

    func perform() async throws -> some ProvidesDialog {
        let store = TodoStore.shared

        switch item.tier {
        case .task:
            try await store.completeTask(taskID: item.id)

        case .subtask:
            guard let parentTaskID = item.parentTaskID else {
                throw TodoError.taskNotFound(item.id)
            }
            _ = try await store.completeSubtask(taskID: parentTaskID, subtaskID: item.id)

        case .subsubtask:
            guard let parentTaskID = item.parentTaskID, let parentSubtaskID = item.parentSubtaskID else {
                throw TodoError.taskNotFound(item.id)
            }
            _ = try await store.completeSubSubtask(
                taskID: parentTaskID,
                subtaskID: parentSubtaskID,
                subsubtaskID: item.id
            )
        }

        let allTasks = try await store.loadTasks()
        await SpotlightIndexer.shared.indexTasks(allTasks)
        NotificationCenter.default.post(name: Notification.Name("TodoAssistant.storeUpdated"), object: nil)

        return .result(dialog: IntentDialog("Completed \(item.tier.rawValue) '\(item.title)'."))
    }
}
