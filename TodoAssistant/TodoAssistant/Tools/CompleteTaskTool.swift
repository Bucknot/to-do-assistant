import Foundation
import FoundationModels

struct CompleteTaskTool: Tool {
    let storeVM: TodoStoreViewModel
    let name = "completeTask"
    let description = "Marks an entire task and all its subtasks as completed at once."

    @Generable
    struct Arguments {
        @Guide(description: "Task ID to complete — UUID string (first 8 characters shown in task list)")
        var taskID: String
    }

    func call(arguments: Arguments) async throws -> String {
        FileLogger.shared.info("Tool: completeTask(task:\(arguments.taskID))", category: "ToolCall")
        let allTasks = try await storeVM.store.loadTasks()
        guard let taskID = ToolExecutor.resolveTaskUUID(arguments.taskID, from: allTasks) else {
            return "Error: Task not found for ID \(arguments.taskID)."
        }
        try await storeVM.completeTask(taskID: taskID)
        let result = "Task and all its subtasks marked as completed."
        FileLogger.shared.info("Tool result: \(result)", category: "ToolCall")
        ToolCallTelemetry.record(name: name, detail: result)
        return result
    }
}
