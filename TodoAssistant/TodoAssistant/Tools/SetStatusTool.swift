import Foundation
import FoundationModels

struct SetStatusTool: Tool {
    let storeVM: TodoStoreViewModel
    let name = "setStatus"
    let description = """
        Changes the status of a task, subtask, or sub-subtask to "open", "in_progress", or "completed". \
        Use this when an item is blocked, delayed, resumed, or needs a status change other than simple completion. \
        When a sub-subtask is delayed, also set its parent subtask/task to the appropriate status. \
        WARNING: omitting subtaskID changes the whole task, and setting a task to completed also marks ALL \
        of its subtasks and sub-subtasks completed. To finish only one item, pass its subtaskID (and \
        subsubtaskID); never set the whole task to completed unless the user said the entire task is done.
        """

    @Generable
    struct Arguments {
        @Guide(description: "Task ID — UUID string (first 8 characters shown in task list)")
        var taskID: String
        @Guide(description: "Subtask ID if changing a subtask or sub-subtask status, omit for task — UUID string")
        var subtaskID: String?
        @Guide(description: "Sub-subtask ID if changing a sub-subtask status, omit for task or subtask — UUID string")
        var subsubtaskID: String?
        @Guide(description: "New status: open, in_progress, or completed")
        var status: String
    }

    func call(arguments: Arguments) async throws -> String {
        FileLogger.shared.info("Tool: setStatus(task:\(arguments.taskID), sub:\(arguments.subtaskID as Any), ssub:\(arguments.subsubtaskID as Any), status:\(arguments.status))", category: "ToolCall")

        guard let status = TaskStatus(rawValue: arguments.status) else {
            let err = "Invalid status '\(arguments.status)'. Use: open, in_progress, or completed."
            ToolCallTelemetry.record(name: name, detail: err)
            return err
        }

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
                try await storeVM.setSubSubtaskStatus(taskID: taskID, subtaskID: subID, subsubtaskID: ssubID, status: status)
                result = "Sub-subtask status changed to \(arguments.status)."
            } else {
                try await storeVM.setSubtaskStatus(taskID: taskID, subtaskID: subID, status: status)
                result = "Subtask status changed to \(arguments.status)."
            }
        } else {
            try await storeVM.setTaskStatus(taskID: taskID, status: status)
            result = "Task status changed to \(arguments.status)."
        }
        FileLogger.shared.info("Tool result: \(result)", category: "ToolCall")
        ToolCallTelemetry.record(name: name, detail: result)
        return result
    }
}
