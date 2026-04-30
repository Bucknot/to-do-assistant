import Foundation
import FoundationModels

struct AddSubSubtaskTool: Tool {
    let storeVM: TodoStoreViewModel
    let name = "addSubSubtask"
    let description = """
        Adds a new sub-subtask under an existing subtask. \
        Use when the user mentions a detailed step within a subtask.
        """

    @Generable
    struct Arguments {
        @Guide(description: "Parent task ID — UUID string (first 8 characters shown in task list)")
        var taskID: String
        @Guide(description: "Parent subtask ID — UUID string (first 8 characters shown in task list)")
        var subtaskID: String
        @Guide(description: "Sub-subtask description")
        var subsubtaskDescription: String
    }

    func call(arguments: Arguments) async throws -> String {
        FileLogger.shared.info("Tool: addSubSubtask(task:\(arguments.taskID), sub:\(arguments.subtaskID), \(arguments.subsubtaskDescription))", category: "ToolCall")
        let allTasks = try await storeVM.store.loadTasks()
        guard let taskID = ToolExecutor.resolveTaskUUID(arguments.taskID, from: allTasks) else {
            return "Error: Task not found for ID \(arguments.taskID)."
        }
        guard let task = allTasks.first(where: { $0.id == taskID }),
              let subtaskID = ToolExecutor.resolveSubtaskUUID(arguments.subtaskID, from: task) else {
            return "Error: Subtask not found for ID \(arguments.subtaskID)."
        }
        let ss = try await storeVM.addSubSubtask(taskID: taskID, subtaskID: subtaskID, description: arguments.subsubtaskDescription)
        let result = "Sub-subtask '\(ss.description)' added to subtask \(arguments.subtaskID) of task \(arguments.taskID)."
        FileLogger.shared.info("Tool result: \(result)", category: "ToolCall")
        ToolCallTelemetry.record(name: name, detail: result)
        return result
    }
}
