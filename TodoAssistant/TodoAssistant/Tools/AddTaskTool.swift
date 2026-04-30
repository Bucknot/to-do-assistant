import Foundation
import FoundationModels

struct AddTaskTool: Tool {
    let storeVM: TodoStoreViewModel
    let name = "addTask"
    let description = """
        Creates a NEW top-level task that does not already exist. \
        Use only when no existing task matches. \
        Include subtasks if the user mentions multiple steps.
        """

    @Generable
    struct Arguments {
        @Guide(description: "High-level task description")
        var taskDescription: String
        @Guide(description: "Optional list of subtask descriptions to create under this task")
        var subtasks: [String]?
    }

    func call(arguments: Arguments) async throws -> String {
        FileLogger.shared.info("Tool: addTask(\(arguments.taskDescription))", category: "ToolCall")
        let task = try await storeVM.addTask(arguments.taskDescription)
        var addedSubs = 0
        if let subs = arguments.subtasks {
            for sub in subs {
                try await storeVM.addSubtask(taskID: task.id, description: sub)
                addedSubs += 1
            }
        }
        let result = addedSubs > 0
            ? "Task '\(arguments.taskDescription)' created with \(addedSubs) subtask(s)."
            : "Task '\(arguments.taskDescription)' created."
        FileLogger.shared.info("Tool result: \(result)", category: "ToolCall")
        ToolCallTelemetry.record(name: name, detail: result)
        return result
    }
}
