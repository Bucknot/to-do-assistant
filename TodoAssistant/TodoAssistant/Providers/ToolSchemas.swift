import Foundation

/// OpenAI-compatible, Claude, and Gemini tool schema arrays shared by all providers.
enum ToolSchemas {

    // MARK: - OpenAI format (used by ChatGPT, Groq, OpenAI-Compatible)

    nonisolated(unsafe) static let openAI: [[String: Any]] = [
        [
            "type": "function",
            "function": [
                "name": "addTask",
                "description": "Create a new task. When the user mentions multiple steps, people, or sub-items, include them in the subtasks array.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "taskDescription": ["type": "string", "description": "Main task description"],
                        "subtasks": ["type": "array", "items": ["type": "string"], "description": "List of subtask descriptions when there are multiple steps or people"],
                    ],
                    "required": ["taskDescription"],
                ] as [String: Any],
            ] as [String: Any],
        ],
        [
            "type": "function",
            "function": [
                "name": "addSubtask",
                "description": "Add a new subtask to an existing task. Optionally include sub-subtasks for detailed steps within the subtask.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "taskID": ["type": "string", "description": "Parent task ID (UUID string, first 8 characters as shown in task context)"],
                        "subtaskDescription": ["type": "string", "description": "Subtask description"],
                        "subsubtasks": ["type": "array", "items": ["type": "string"], "description": "Optional list of sub-subtask descriptions for detailed steps within this subtask"],
                    ],
                    "required": ["taskID", "subtaskDescription"],
                ] as [String: Any],
            ] as [String: Any],
        ],
        [
            "type": "function",
            "function": [
                "name": "addSubSubtask",
                "description": "Add a new sub-subtask under an existing subtask. Use when the user mentions a detailed step within a subtask.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "taskID": ["type": "string", "description": "Parent task ID (UUID string, first 8 characters as shown in task context)"],
                        "subtaskID": ["type": "string", "description": "Parent subtask ID (UUID string, first 8 characters as shown in task context)"],
                        "subsubtaskDescription": ["type": "string", "description": "Sub-subtask description"],
                    ],
                    "required": ["taskID", "subtaskID", "subsubtaskDescription"],
                ] as [String: Any],
            ] as [String: Any],
        ],
        [
            "type": "function",
            "function": [
                "name": "completeSubtask",
                "description": "Mark a specific subtask as completed (also completes all its sub-subtasks). Use when the user says they finished a subtask.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "taskID": ["type": "string", "description": "Parent task ID (UUID string, first 8 characters as shown in task context)"],
                        "subtaskID": ["type": "string", "description": "Subtask ID to complete (UUID string, first 8 characters as shown in task context)"],
                    ],
                    "required": ["taskID", "subtaskID"],
                ] as [String: Any],
            ] as [String: Any],
        ],
        [
            "type": "function",
            "function": [
                "name": "completeTask",
                "description": "Mark a task as completed. Only use for tasks without subtasks. If the task has subtasks, use completeSubtask for each one instead.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "taskID": ["type": "string", "description": "Task ID to complete (UUID string, first 8 characters as shown in task context)"],
                    ],
                    "required": ["taskID"],
                ] as [String: Any],
            ] as [String: Any],
        ],
        [
            "type": "function",
            "function": [
                "name": "updateItem",
                "description": "Update the description of a task, subtask, or sub-subtask. Call this when the user provides new information, renames, or adds details. newDescription must contain the complete updated text.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "taskID": ["type": "string", "description": "Task ID (UUID string, first 8 characters as shown in task context)"],
                        "subtaskID": ["type": "string", "description": "Subtask ID (UUID string; omit when updating a task)"],
                        "subsubtaskID": ["type": "string", "description": "Sub-subtask ID (UUID string; omit when updating a task or subtask)"],
                        "newDescription": ["type": "string", "description": "The complete new description text"],
                    ],
                    "required": ["taskID", "newDescription"],
                ] as [String: Any],
            ] as [String: Any],
        ],
        [
            "type": "function",
            "function": [
                "name": "setStatus",
                "description": "Change the status of a task, subtask, or sub-subtask. Use open for delayed/blocked, in_progress for started, completed for finished. WARNING: omitting subtaskID changes the whole TASK, and setting a task to completed also marks ALL of its subtasks and sub-subtasks completed. To finish only one item, pass its subtaskID (and subsubtaskID); never set the whole task to completed unless the user said the entire task is done.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "taskID": ["type": "string", "description": "Task ID (UUID string, first 8 characters as shown in task context)"],
                        "subtaskID": ["type": "string", "description": "Subtask ID (UUID string; omit when changing task status)"],
                        "subsubtaskID": ["type": "string", "description": "Sub-subtask ID (UUID string; omit when changing task or subtask status)"],
                        "status": ["type": "string", "enum": ["open", "in_progress", "completed"], "description": "New status"],
                    ],
                    "required": ["taskID", "status"],
                ] as [String: Any],
            ] as [String: Any],
        ],
        [
            "type": "function",
            "function": [
                "name": "searchTasks",
                "description": "Search tasks by keywords. Use when you need to find a task not shown in CURRENT TASKS. Pass ticket IDs, names, or PR numbers as the query. Never call with an empty query.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "query": ["type": "string", "description": "Free-text keywords to search (ticket ID, name, PR number, etc.)"],
                    ],
                    "required": ["query"],
                ] as [String: Any],
            ] as [String: Any],
        ],
        [
            "type": "function",
            "function": [
                "name": "getStatus",
                "description": "DISCOURAGED. Returns a large payload. Use searchTasks with keywords (ticket ID, person name, PR number) instead. Only call getStatus when the user explicitly asks to see the entire list.",
                "parameters": [
                    "type": "object",
                    "properties": [:],
                    "required": [],
                ] as [String: Any],
            ] as [String: Any],
        ],
    ]

    // MARK: - Anthropic Claude format (input_schema instead of parameters)

    nonisolated(unsafe) static let claude: [[String: Any]] = openAI.map { tool in
        guard var fn = tool["function"] as? [String: Any] else { return tool }
        if let params = fn["parameters"] {
            fn["input_schema"] = params
            fn.removeValue(forKey: "parameters")
        }
        return fn
    }

    // MARK: - Google Gemini format (functionDeclarations)

    nonisolated(unsafe) static let gemini: [[String: Any]] = openAI.compactMap { tool in
        guard let fn = tool["function"] as? [String: Any] else { return nil }
        return fn
    }
}
