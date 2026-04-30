import Foundation
import FoundationModels

struct CompleteSubtaskTool: Tool {
    let storeVM: TodoStoreViewModel
    let name = "completeSubtask"
    let description = "Marks a subtask as completed. Use when the user says they did something that matches an existing subtask."

    @Generable
    struct Arguments {
        @Guide(description: "Parent task ID — UUID string (first 8 characters shown in task list)")
        var taskID: String
        @Guide(description: "Subtask ID to complete — UUID string (first 8 characters shown in task list)")
        var subtaskID: String
    }

    func call(arguments: Arguments) async throws -> String {
        FileLogger.shared.info("Tool: completeSubtask(task:\(arguments.taskID), sub:\(arguments.subtaskID))", category: "ToolCall")
        let allTasks = try await storeVM.store.loadTasks()
        guard let taskID = ToolExecutor.resolveTaskUUID(arguments.taskID, from: allTasks) else {
            return "Error: Task not found for ID \(arguments.taskID)."
        }
        guard let task = allTasks.first(where: { $0.id == taskID }),
              let subtaskID = ToolExecutor.resolveSubtaskUUID(arguments.subtaskID, from: task) else {
            return "Error: Subtask not found for ID \(arguments.subtaskID)."
        }
        let autoCompleted = try await storeVM.completeSubtask(taskID: taskID, subtaskID: subtaskID)
        let result = autoCompleted
            ? "Subtask completed. All subtasks done — parent task auto-completed."
            : "Subtask marked as completed."
        FileLogger.shared.info("Tool result: \(result)", category: "ToolCall")
        ToolCallTelemetry.record(name: name, detail: result)
        return result
    }
}
