import Foundation

/// Shared tool execution logic used by all LLM providers.
struct ToolExecutor: Sendable {
    // MARK: - Dependencies
    let storeVM: TodoStoreViewModel

    // MARK: - Execute a tool call by name with dictionary arguments

    private static let fullListTools: Set<String> = ["getStatus", "listTasks", "getTasks", "get_status", "list_tasks"]
    private static let fullListThreshold = 2000

    func execute(name: String, arguments: [String: Any]) async throws -> String {
        let result = try await performExecute(name: name, arguments: arguments)
        ToolCallTelemetry.record(name: name, detail: result)
        if Self.fullListTools.contains(name) {
            FileLogger.shared.warn(
                "FULL_LIST_TOOL: \(name) returned \(result.count) chars — prefer searchTasks",
                category: "ToolCall"
            )
        }
        return result
    }

    private func performExecute(name: String, arguments: [String: Any]) async throws -> String {
        switch name {
        case "addTask":
            let desc = Self.stringValue(arguments["taskDescription"]) ?? ""
            let task = try await storeVM.addTask(desc)
            let shortID = String(task.id.uuidString.prefix(8))
            if let subs = arguments["subtasks"] as? [String] {
                for sub in subs {
                    try await storeVM.addSubtask(taskID: task.id, description: sub)
                }
                return "Task '\(desc)' created with \(subs.count) subtask(s). taskID=\(shortID)"
            }
            if let subs = arguments["subtasks"] as? [Any] {
                for sub in subs {
                    if let s = sub as? String {
                        try await storeVM.addSubtask(taskID: task.id, description: s)
                    }
                }
                return "Task '\(desc)' created with \(subs.count) subtask(s). taskID=\(shortID)"
            }
            return "Task '\(desc)' created. taskID=\(shortID)"

        case "addSubtask":
            let allTasks = try await storeVM.store.loadTasks()
            let taskID: UUID
            if let resolved = Self.resolveTaskUUID(arguments["taskID"], from: allTasks) {
                taskID = resolved
            } else if allTasks.count == 1 {
                taskID = allTasks[0].id
            } else if let first = allTasks.first {
                taskID = first.id
            } else {
                return "Error: No tasks found to add a subtask to."
            }
            let desc = Self.stringValue(arguments["subtaskDescription"]) ?? ""
            let sub = try await storeVM.addSubtask(taskID: taskID, description: desc)
            if let subs = arguments["subsubtasks"] as? [String], !subs.isEmpty {
                for s in subs {
                    try await storeVM.addSubSubtask(taskID: taskID, subtaskID: sub.id, description: s)
                }
                return "Subtask '\(sub.description)' added with \(subs.count) sub-subtask(s)."
            }
            if let subs = arguments["subsubtasks"] as? [Any], !subs.isEmpty {
                for s in subs {
                    if let str = s as? String {
                        try await storeVM.addSubSubtask(taskID: taskID, subtaskID: sub.id, description: str)
                    }
                }
                return "Subtask '\(sub.description)' added with \(subs.count) sub-subtask(s)."
            }
            return "Subtask '\(sub.description)' added."

        case "addSubSubtask":
            let allTasks = try await storeVM.store.loadTasks()
            guard let taskID = Self.resolveTaskUUID(arguments["taskID"], from: allTasks) else {
                return "Error: taskID is required and must be a valid UUID or 8-character prefix."
            }
            guard let task = allTasks.first(where: { $0.id == taskID }),
                  let subtaskID = Self.resolveSubtaskUUID(arguments["subtaskID"], from: task) else {
                return "Error: subtaskID is required and must be a valid UUID or 8-character prefix."
            }
            let desc = Self.stringValue(arguments["subsubtaskDescription"]) ?? ""
            let ss = try await storeVM.addSubSubtask(taskID: taskID, subtaskID: subtaskID, description: desc)
            return "Sub-subtask '\(ss.description)' added."

        case "completeSubtask":
            let allTasks = try await storeVM.store.loadTasks()
            guard let taskID = Self.resolveTaskUUID(arguments["taskID"], from: allTasks) else {
                return "Error: taskID is required."
            }
            guard let task = allTasks.first(where: { $0.id == taskID }),
                  let subID = Self.resolveSubtaskUUID(arguments["subtaskID"], from: task) else {
                if let task = allTasks.first(where: { $0.id == taskID }), task.subtasks.isEmpty {
                    try await storeVM.completeTask(taskID: taskID)
                    return "Task marked completed (no subtasks)."
                }
                return "Error: subtaskID is required."
            }
            if task.subtasks.isEmpty {
                try await storeVM.completeTask(taskID: taskID)
                return "Task marked completed (no subtasks)."
            }
            let auto = try await storeVM.completeSubtask(taskID: taskID, subtaskID: subID)
            return auto ? "Subtask completed. Parent task auto-completed." : "Subtask completed."

        case "completeTask":
            let allTasks = try await storeVM.store.loadTasks()
            guard let taskID = Self.resolveTaskUUID(arguments["taskID"], from: allTasks) else {
                return "Error: taskID is required."
            }
            try await storeVM.completeTask(taskID: taskID)
            return "Task and all subtasks marked completed."

        case "updateItem":
            let allTasks = try await storeVM.store.loadTasks()
            guard let taskID = Self.resolveTaskUUID(arguments["taskID"], from: allTasks) else {
                return "Error: taskID is required."
            }
            let newDesc = Self.stringValue(arguments["newDescription"]) ?? ""
            guard !newDesc.isEmpty else {
                return "Error: newDescription is required. Provide the updated text."
            }
            let task = allTasks.first(where: { $0.id == taskID })
            if let rawSubID = arguments["subtaskID"], !(rawSubID is NSNull),
               let task = task,
               let subID = Self.resolveSubtaskUUID(rawSubID, from: task) {
                if let rawSsubID = arguments["subsubtaskID"], !(rawSsubID is NSNull),
                   let sub = task.subtasks.first(where: { $0.id == subID }),
                   let ssubID = Self.resolveSubSubtaskUUID(rawSsubID, from: sub) {
                    try await storeVM.updateSubSubtask(taskID: taskID, subtaskID: subID, subsubtaskID: ssubID, newDescription: newDesc)
                    return "Sub-subtask updated."
                }
                try await storeVM.updateSubtask(taskID: taskID, subtaskID: subID, newDescription: newDesc)
                return "Subtask updated."
            }
            if let task = task, !task.subtasks.isEmpty {
                let stopWords: Set<String> = [
                    "the", "a", "an", "to", "with", "and", "or", "for", "in", "on",
                    "at", "by", "of", "is", "it", "be", "do", "has", "was", "not",
                ]
                let descLower = newDesc.lowercased()
                for sub in task.subtasks {
                    if let match = sub.subsubtasks.first(where: { ss in
                        let keywords = ss.description.lowercased()
                            .split(separator: " ")
                            .map(String.init)
                            .filter { $0.count > 2 && !stopWords.contains($0) }
                        return keywords.contains(where: { descLower.contains($0) })
                    }) {
                        try await storeVM.updateSubSubtask(taskID: taskID, subtaskID: sub.id, subsubtaskID: match.id, newDescription: newDesc)
                        return "Sub-subtask updated."
                    }
                }
                if let match = task.subtasks.first(where: { sub in
                    let keywords = sub.description.lowercased()
                        .split(separator: " ")
                        .map(String.init)
                        .filter { $0.count > 2 && !stopWords.contains($0) }
                    return keywords.contains(where: { descLower.contains($0) })
                }) {
                    try await storeVM.updateSubtask(taskID: taskID, subtaskID: match.id, newDescription: newDesc)
                    return "Subtask updated."
                }
            }
            try await storeVM.updateTask(taskID: taskID, newDescription: newDesc)
            return "Task updated."

        case "setStatus", "updateStatus", "update_status", "status", "set_status":
            let allTasks = try await storeVM.store.loadTasks()
            let taskID: UUID
            if let resolved = Self.resolveTaskUUID(arguments["taskID"], from: allTasks) {
                taskID = resolved
            } else if allTasks.count == 1 {
                taskID = allTasks[0].id
            } else if let statusStr = Self.stringValue(arguments["status"]),
                      statusStr == "in_progress",
                      let mostRecent = allTasks.filter({ $0.status != .completed }).first {
                taskID = mostRecent.id
            } else if let first = allTasks.first {
                taskID = first.id
            } else {
                return "Error: No tasks found."
            }
            var statusStr = Self.stringValue(arguments["status"]) ?? "open"
            if ["on_hold", "on hold", "blocked", "delayed", "paused", "skip", "skipped",
                "skipping", "hold", "pause", "waiting", "wait"].contains(statusStr.lowercased()) {
                statusStr = "open"
            }
            if ["done", "complete", "finish", "finished"].contains(statusStr.lowercased()) {
                statusStr = "completed"
            }
            guard let status = TaskStatus(rawValue: statusStr) else {
                return "Invalid status '\(statusStr)'. Use: open, in_progress, or completed."
            }
            let task = allTasks.first(where: { $0.id == taskID })
            if let rawSubID = arguments["subtaskID"], !(rawSubID is NSNull),
               let task = task,
               let subID = Self.resolveSubtaskUUID(rawSubID, from: task) {
                if let rawSsubID = arguments["subsubtaskID"], !(rawSsubID is NSNull),
                   let sub = task.subtasks.first(where: { $0.id == subID }),
                   let ssubID = Self.resolveSubSubtaskUUID(rawSsubID, from: sub) {
                    try await storeVM.setSubSubtaskStatus(taskID: taskID, subtaskID: subID, subsubtaskID: ssubID, status: status)
                    return "Sub-subtask status changed to \(statusStr)."
                }
                try await storeVM.setSubtaskStatus(taskID: taskID, subtaskID: subID, status: status)
                return "Subtask status changed to \(statusStr)."
            }
            if status == .open {
                let currentTasks = try await storeVM.store.loadTasks()
                if let task = currentTasks.first(where: { $0.id == taskID }),
                   !task.subtasks.isEmpty,
                   let inProgressSub = task.subtasks.first(where: { $0.status == .inProgress }) {
                    try await storeVM.setSubtaskStatus(taskID: taskID, subtaskID: inProgressSub.id, status: status)
                    return "Subtask status changed to \(statusStr)."
                }
            }
            try await storeVM.setTaskStatus(taskID: taskID, status: status)
            return "Task status changed to \(statusStr)."

        case "searchTasks", "search_tasks":
            let query = Self.stringValue(arguments["query"]) ?? ""
            let allTasks = try await storeVM.store.loadTasks()
            if let result = PromptContext.searchTasksContext(query: query, tasks: allTasks) {
                return result
            }
            return "Error: query is required. Pass keywords (ticket ID, name, PR number) to search tasks. Do NOT call searchTasks with an empty query."

        case "getStatus", "listTasks", "getTasks", "get_status", "list_tasks":
            return "getStatus is deprecated. Use searchTasks with keywords (ticket ID, name, PR number) to find tasks. Full task dumps are disabled to reduce token usage."

        default:
            return "Unknown tool: \(name). Only use: addTask, addSubtask, addSubSubtask, completeSubtask, completeTask, updateItem, setStatus, searchTasks."
        }
    }

    // MARK: - Value coercion helpers

    static func stringValue(_ value: Any?) -> String? {
        value as? String
    }

    /// Resolves a task UUID from a raw value. Accepts UUID objects, full UUID strings, or
    /// 8-character short prefixes (O(n) linear scan over task list).
    static func resolveTaskUUID(_ value: Any?, from tasks: [TodoTask]) -> UUID? {
        if let u = value as? UUID { return u }
        if let s = value as? String {
            if let full = UUID(uuidString: s) { return full }
            return tasks.first(where: { $0.id.uuidString.hasPrefix(s) })?.id
        }
        return nil
    }

    /// Resolves a subtask UUID within a specific task (O(n) over subtask list).
    static func resolveSubtaskUUID(_ value: Any?, from task: TodoTask) -> UUID? {
        if let u = value as? UUID { return u }
        if let s = value as? String {
            if let full = UUID(uuidString: s) { return full }
            return task.subtasks.first(where: { $0.id.uuidString.hasPrefix(s) })?.id
        }
        return nil
    }

    /// Resolves a sub-subtask UUID within a specific subtask (O(n) over sub-subtask list).
    static func resolveSubSubtaskUUID(_ value: Any?, from subtask: Subtask) -> UUID? {
        if let u = value as? UUID { return u }
        if let s = value as? String {
            if let full = UUID(uuidString: s) { return full }
            return subtask.subsubtasks.first(where: { $0.id.uuidString.hasPrefix(s) })?.id
        }
        return nil
    }
}

// MARK: - Chat UI: tool call telemetry

enum ToolCallTelemetry {
    static let notification = Notification.Name("TodoAssistant.toolExecuted")

    static func record(name: String, detail: String) {
        Task { @MainActor in
            NotificationCenter.default.post(
                name: notification,
                object: nil,
                userInfo: ["name": name, "detail": detail]
            )
        }
    }
}
