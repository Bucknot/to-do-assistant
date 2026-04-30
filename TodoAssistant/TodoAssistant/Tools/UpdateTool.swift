import Foundation
import FoundationModels

struct UpdateTool: Tool {
    let storeVM: TodoStoreViewModel
    let name = "updateItem"
    let description = """
        Updates the description text of a task, subtask, or sub-subtask. \
        Use when the user shares new info, adds context, or corrects details about an existing item.
        """

    @Generable
    struct Arguments {
        @Guide(description: "Task ID to update — UUID string (first 8 characters shown in task list)")
        var taskID: String
        @Guide(description: "Subtask ID if updating a subtask or sub-subtask, omit for task — UUID string")
        var subtaskID: String?
        @Guide(description: "Sub-subtask ID if updating a sub-subtask, omit for task or subtask — UUID string")
        var subsubtaskID: String?
        @Guide(description: "Updated description text with the new info included")
        var newDescription: String
    }

    func call(arguments: Arguments) async throws -> String {
        FileLogger.shared.info("Tool: updateItem(task:\(arguments.taskID), sub:\(arguments.subtaskID as Any), ssub:\(arguments.subsubtaskID as Any))", category: "ToolCall")
        let allTasks = try await storeVM.store.loadTasks()
        guard let taskID = ToolExecutor.resolveTaskUUID(arguments.taskID, from: allTasks) else {
            return "Error: Task not found for ID \(arguments.taskID)."
        }
        let task = allTasks.first(where: { $0.id == taskID })
        let result: String
        if let rawSubID = arguments.subtaskID,
           let task = task,
           let subID = ToolExecutor.resolveSubtaskUUID(rawSubID, from: task) {
            if let rawSsubID = arguments.subsubtaskID,
               let sub = task.subtasks.first(where: { $0.id == subID }),
               let ssubID = ToolExecutor.resolveSubSubtaskUUID(rawSsubID, from: sub) {
                try await storeVM.updateSubSubtask(taskID: taskID, subtaskID: subID, subsubtaskID: ssubID, newDescription: arguments.newDescription)
                result = "Sub-subtask updated to: \(arguments.newDescription)"
            } else {
                try await storeVM.updateSubtask(taskID: taskID, subtaskID: subID, newDescription: arguments.newDescription)
                result = "Subtask updated to: \(arguments.newDescription)"
            }
        } else {
            try await storeVM.updateTask(taskID: taskID, newDescription: arguments.newDescription)
            result = "Task updated to: \(arguments.newDescription)"
        }
        FileLogger.shared.info("Tool result: \(result)", category: "ToolCall")
        ToolCallTelemetry.record(name: name, detail: result)
        return result
    }
}
