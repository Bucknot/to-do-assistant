import Foundation
import FoundationModels

struct AddSubtaskTool: Tool {
    let storeVM: TodoStoreViewModel
    let name = "addSubtask"
    let description = """
        Adds a new subtask under an existing task. \
        Use when the user mentions a new step for a task that already exists.
        """

    @Generable
    struct Arguments {
        @Guide(description: "Parent task ID — UUID string (first 8 characters shown in task list)")
        var taskID: String
        @Guide(description: "Subtask description")
        var subtaskDescription: String
        @Guide(description: "Optional list of sub-subtask descriptions to create under this subtask")
        var subsubtasks: [String]?
    }

    func call(arguments: Arguments) async throws -> String {
        FileLogger.shared.info("Tool: addSubtask(task:\(arguments.taskID), \(arguments.subtaskDescription))", category: "ToolCall")
        let allTasks = try await storeVM.store.loadTasks()
        guard let taskID = ToolExecutor.resolveTaskUUID(arguments.taskID, from: allTasks) else {
            return "Error: Task not found for ID \(arguments.taskID)."
        }
        let sub = try await storeVM.addSubtask(taskID: taskID, description: arguments.subtaskDescription)
        var addedSubs = 0
        if let subs = arguments.subsubtasks {
            for s in subs {
                try await storeVM.addSubSubtask(taskID: taskID, subtaskID: sub.id, description: s)
                addedSubs += 1
            }
        }
        let result = addedSubs > 0
            ? "Subtask '\(sub.description)' added with \(addedSubs) sub-subtask(s)."
            : "Subtask '\(sub.description)' added to task \(arguments.taskID)."
        FileLogger.shared.info("Tool result: \(result)", category: "ToolCall")
        ToolCallTelemetry.record(name: name, detail: result)
        return result
    }
}
