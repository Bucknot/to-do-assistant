import Foundation

actor OllamaProvider: ModelProvider {
    nonisolated let kind = ModelProviderKind.ollama
    private let toolExec: ToolExecutor
    private let baseURL: String
    private let model: String
    /// Sent as Ollama's `think` flag. `nil` once we learn the model has no thinking mode.
    private var think: Bool?
    private let flog = FileLogger.shared

    private var conversationMessages: [OllamaMessage] = []

    private static let maxIterations = 5

    init(storeVM: TodoStoreViewModel, baseURL: String = "http://127.0.0.1:11434", model: String = "llama3.2",
         thinking: Bool = false) {
        self.toolExec = ToolExecutor(storeVM: storeVM)
        self.baseURL = baseURL
        self.model = model
        self.think = thinking
    }

    var isAvailable: Bool {
        get async {
            guard let url = URL(string: "\(baseURL)/api/tags") else { return false }
            var req = URLRequest(url: url)
            req.timeoutInterval = 3
            do {
                let (_, resp) = try await URLSession.shared.data(for: req)
                return (resp as? HTTPURLResponse)?.statusCode == 200
            } catch {
                return false
            }
        }
    }

    func respond(to prompt: String, todoContext: String) async throws -> String {
        let systemMsg = OllamaMessage(role: "system", content: SystemPrompt.build(todoContext: todoContext))
        if conversationMessages.isEmpty {
            conversationMessages = [systemMsg]
            flog.info("Ollama: new conversation started", category: "Ollama")
        } else {
            conversationMessages[0] = systemMsg
        }

        conversationMessages.append(OllamaMessage(role: "user", content: prompt))
        flog.info("Ollama: user prompt: \(prompt.prefix(200))", category: "Ollama")

        var messages = conversationMessages

        for iteration in 0..<Self.maxIterations {
            let response = try await chat(messages: messages, iteration: iteration)

            messages.append(response.message)

            let effectiveToolCalls = response.message.toolCalls ?? []

            if effectiveToolCalls.isEmpty {
                let text = response.message.content?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Done."

                // Some Ollama models embed JSON tool calls in content instead of tool_calls.
                if let jsonCalls = Self.parseJSONToolCalls(from: text), !jsonCalls.isEmpty {
                    flog.info("Ollama: detected \(jsonCalls.count) tool call(s) in content [\(iteration+1)]", category: "Ollama")
                    for tc in jsonCalls {
                        flog.info("Ollama: content tool call [\(iteration+1)]: \(tc.function.name)", category: "Ollama")
                        let result = await executeTool(name: tc.function.name, arguments: tc.function.arguments)
                        flog.info("Ollama: tool result: \(result.prefix(120))", category: "Ollama")
                        messages.append(OllamaMessage(role: "tool", content: result))
                    }
                    continue
                }

                // Fallback: if list is empty and model gave no tool calls, auto-create
                if let autoResult = await autoCreateIfEmpty(prompt: prompt) {
                    flog.info("Ollama: auto-created task from prompt", category: "Ollama")
                    conversationMessages = messages
                    return autoResult
                }

                conversationMessages = messages
                let reply = SystemPrompt.stripInternalIDs(text)
                flog.info("Ollama: response (\(reply.count) chars)", category: "Ollama")
                return reply.isEmpty ? "Done." : reply
            }

            for tc in effectiveToolCalls {
                flog.info("Ollama: tool call [\(iteration+1)]: \(tc.function.name)", category: "Ollama")

                // Guard: setStatus("in_progress") on existing task where model skips
                if tc.function.name == "setStatus" {
                    let allTasks = (try? await toolExec.storeVM.store.loadTasks()) ?? []
                    let taskID = Self.resolveAnyCodableUUID(tc.function.arguments["taskID"], from: allTasks)
                    let statusStr = ToolExecutor.stringValue(tc.function.arguments["status"]?.value) ?? ""
                    let startingPhrases = ["i'm starting", "starting on", "started on", "working on",
                                            "i started", "just started", "starting to", "working on the"]
                    if taskID == nil && statusStr == "in_progress",
                       let tasks = try? await toolExec.storeVM.store.loadTasks(),
                       tasks.filter({ $0.status != .completed }).isEmpty {
                        // Only auto-create if the model didn't ALSO explicitly call addTask in this same batch
                        if !effectiveToolCalls.contains(where: { $0.function.name == "addTask" }) {
                            if let autoResult = await autoCreateIfEmpty(prompt: prompt) {
                                flog.info("Ollama: auto-created+started task from setStatus(0) on empty/done list", category: "Ollama")
                                messages.append(OllamaMessage(role: "tool", content: autoResult))
                                continue
                            }
                        }
                    } else if statusStr == "in_progress" || startingPhrases.contains(where: { prompt.lowercased().contains($0) }) {
                        if let tasks = try? await toolExec.storeVM.store.loadTasks() {
                            let lower = prompt.lowercased()
                            let stopWords: Set<String> = ["the", "a", "an", "to", "with", "and", "or", "for", "in", "on", "at", "by", "of", "is", "it", "my", "this", "that"]
                            // If a task exists that matches the prompt, ensure it gets set to in_progress
                            if let matchingTask = tasks.first(where: { task in
                                let kws = task.description.lowercased().split(separator: " ").map(String.init).filter { $0.count > 2 && !stopWords.contains($0) }
                                return kws.contains(where: { lower.contains($0) })
                            }), matchingTask.status == .open {
                                let _ = try? await toolExec.execute(name: "setStatus", arguments: ["taskID": matchingTask.id, "status": "in_progress"] as [String: Any])
                            }
                        }
                    }
                }

                // Guard: skip completeSubtask if the subtask wasn't mentioned in the prompt
                if tc.function.name == "completeSubtask" {
                    if let skipMsg = await shouldSkipCompletion(prompt: prompt, arguments: tc.function.arguments) {
                        flog.info("Ollama: skipped completion — \(skipMsg)", category: "Ollama")
                        messages.append(OllamaMessage(role: "tool", content: skipMsg))
                        continue
                    }
                }

                // Guard: convert updateItem to completion when prompt indicates
                // the user finished something (prevents misclassification)
                if tc.function.name == "updateItem" || tc.function.name == "setStatus" {
                    let allTasks2 = (try? await toolExec.storeVM.store.loadTasks()) ?? []
                    let taskID = Self.resolveAnyCodableUUID(tc.function.arguments["taskID"], from: allTasks2)
                    if let convertResult = await convertUpdateOnCompletedToNewTask(taskID: taskID, prompt: prompt, arguments: tc.function.arguments) {
                        flog.info("Ollama: converted updateItem/setStatus-on-completed to new task", category: "Ollama")
                        messages.append(OllamaMessage(role: "tool", content: convertResult))
                        continue
                    }
                    if tc.function.name == "updateItem" {
                        if let convertResult = await convertUpdateToCompletion(taskID: taskID, prompt: prompt, arguments: tc.function.arguments) {
                            flog.info("Ollama: converted updateItem to completion", category: "Ollama")
                            messages.append(OllamaMessage(role: "tool", content: convertResult))
                            continue
                        }
                        if let convertResult = await convertUpdateToSubtasks(taskID: taskID, prompt: prompt, tasks: allTasks2) {
                            flog.info("Ollama: converted updateItem to subtask addition", category: "Ollama")
                            messages.append(OllamaMessage(role: "tool", content: convertResult))
                            continue
                        }
                    }
                }

                // Guard: convert completeTask to filtered individual completions
                // when the task has subtasks (prevents over-completion)
                // If it has NO subtasks, check shouldSkipTaskCompletion
                if tc.function.name == "completeTask" {
                    let allTasks3 = (try? await toolExec.storeVM.store.loadTasks()) ?? []
                    let taskID = Self.resolveAnyCodableUUID(tc.function.arguments["taskID"], from: allTasks3)
                    if let convertResult = await convertCompleteTask(taskID: taskID, tasks: allTasks3, prompt: prompt) {
                        flog.info("Ollama: converted completeTask to filtered completions", category: "Ollama")
                        messages.append(OllamaMessage(role: "tool", content: convertResult))
                        continue
                    } else if let skipMsg = await shouldSkipTaskCompletion(prompt: prompt, taskID: taskID) {
                        flog.info("Ollama: skipped task completion — \(skipMsg)", category: "Ollama")
                        messages.append(OllamaMessage(role: "tool", content: skipMsg))
                        continue
                    }
                }

                // Guard: addTask when existing task already matches prompt subject
                // (model creates new task instead of adding subtasks to existing) →
                // redirect to addSubtask on the existing task.
                if tc.function.name == "addTask" {
                    let newDesc = ToolExecutor.stringValue(tc.function.arguments["taskDescription"]?.value) ?? ""
                    if let redirect = await redirectAddTaskToSubtask(newDesc: newDesc, prompt: prompt) {
                        flog.info("Ollama: redirected addTask to addSubtask on existing task", category: "Ollama")
                        messages.append(OllamaMessage(role: "tool", content: redirect))
                        continue
                    }
                }

                let result = await executeTool(
                    name: tc.function.name,
                    arguments: tc.function.arguments
                )
                flog.info("Ollama: tool result: \(result.prefix(120))", category: "Ollama")
                messages.append(OllamaMessage(role: "tool", content: result))

                // Post-process: if addTask created a task without subtasks, auto-add them
                if tc.function.name == "addTask" {
                    if let tasks = try? await toolExec.storeVM.store.loadTasks(),
                       let lastTask = tasks.first,
                       lastTask.subtasks.isEmpty,
                       let addResult = await autoAddSubtasksAfterCreate(prompt: prompt, taskID: lastTask.id) {
                        flog.info("Ollama: auto-added subtasks after create", category: "Ollama")
                        messages.append(OllamaMessage(role: "tool", content: addResult))
                    }
                }
            }
        }

        return "I had trouble processing that. Please try again."
    }

    func resetSession() async {
        conversationMessages = []
        flog.info("Ollama: session reset", category: "Ollama")
    }

    // MARK: - Ollama /api/chat

    private func chat(messages: [OllamaMessage], iteration: Int) async throws -> OllamaChatResponse {
        guard let url = URL(string: "\(baseURL)/api/chat") else {
            throw OllamaError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 120

        let body = OllamaChatRequest(
            model: model,
            messages: messages,
            tools: Self.tools,
            stream: false,
            keepAlive: "15m",
            think: think
        )
        request.httpBody = try JSONEncoder().encode(body)

        let t0 = CFAbsoluteTimeGetCurrent()
        let (data, httpResponse) = try await URLSession.shared.data(for: request)
        let elapsed = CFAbsoluteTimeGetCurrent() - t0
        flog.info(
            String(format: "Ollama: /api/chat round %d done in %.2fs (%d messages in, %d bytes out)",
                   iteration + 1, elapsed, messages.count, data.count),
            category: "Ollama"
        )

        guard let status = (httpResponse as? HTTPURLResponse)?.statusCode, (200...299).contains(status) else {
            let text = String(data: data, encoding: .utf8) ?? "Unknown error"
            // Models without a thinking mode may reject the flag; drop it and retry once.
            if think != nil, text.lowercased().contains("think") {
                flog.info("Ollama: \(model) rejected think flag, retrying without it", category: "Ollama")
                think = nil
                return try await chat(messages: messages, iteration: iteration)
            }
            throw OllamaError.apiError(text)
        }
        return try JSONDecoder().decode(OllamaChatResponse.self, from: data)
    }

    // MARK: - Tool execution (delegates to shared ToolExecutor)

    private func executeTool(name: String, arguments: [String: AnyCodable]) async -> String {
        nonisolated(unsafe) let plainArgs = arguments.mapValues { $0.value }
        do {
            return try await toolExec.execute(name: name, arguments: plainArgs)
        } catch {
            return "Error: \(error.localizedDescription)"
        }
    }

    /// Resolves a task UUID from an AnyCodable value (UUID object or prefix/full UUID string).
    private static func resolveAnyCodableUUID(_ codable: AnyCodable?, from tasks: [TodoTask]) -> UUID? {
        guard let codable else { return nil }
        if let uuid = codable.value as? UUID { return uuid }
        if let s = codable.stringValue {
            if let full = UUID(uuidString: s) { return full }
            return tasks.first(where: { $0.id.uuidString.hasPrefix(s) })?.id
        }
        return nil
    }

    // MARK: - Completion guard

    /// Returns a skip message if the target subtask isn't mentioned in the user's prompt,
    /// or if it's mentioned in a "not done" context. Returns nil to allow execution.
    /// Uses distinctive keywords (unique to each subtask among its siblings) to avoid
    /// false positives from shared words like "talk".
    private func shouldSkipCompletion(prompt: String, arguments: [String: AnyCodable]) async -> String? {
        guard let tasks = try? await toolExec.storeVM.store.loadTasks() else { return nil }

        let taskIDVal = arguments["taskID"]?.value
        let subIDVal = arguments["subtaskID"]?.value

        let task: TodoTask?
        if let uuid = taskIDVal as? UUID {
            task = tasks.first(where: { $0.id == uuid })
        } else if let s = (taskIDVal as? String) {
            task = tasks.first(where: { $0.id.uuidString == s || $0.id.uuidString.hasPrefix(s) })
        } else { return nil }

        guard let task else { return nil }

        let sub: Subtask?
        if let uuid = subIDVal as? UUID {
            sub = task.subtasks.first(where: { $0.id == uuid })
        } else if let s = (subIDVal as? String) {
            sub = task.subtasks.first(where: { $0.id.uuidString == s || $0.id.uuidString.hasPrefix(s) })
        } else { return nil }

        guard let sub else { return nil }

        let stopWords: Set<String> = [
            "the", "a", "an", "to", "with", "and", "or", "for", "in", "on",
            "at", "by", "of", "is", "it", "be", "do", "has", "was", "not",
        ]

        let promptLower = prompt.lowercased()

        // "finished everything / all / done with all" → allow completing any subtask
        let completesAllPhrases = ["everything", "all of it", "all subtasks", "all of them",
                                   "the whole", "the entire", "fully done", "all done"]
        if completesAllPhrases.contains(where: { promptLower.contains($0) }) {
            return nil
        }

        let subKeywords = sub.description.lowercased()
            .split(separator: " ")
            .map(String.init)
            .filter { $0.count > 2 && !stopWords.contains($0) }

        let siblingWords = Set(task.subtasks
            .filter { $0.id != sub.id }
            .flatMap { $0.description.lowercased().split(separator: " ").map(String.init) }
            .filter { $0.count > 2 && !stopWords.contains($0) })

        let distinctive = subKeywords.filter { !siblingWords.contains($0) }
        let matchKeywords = distinctive.isEmpty ? subKeywords : distinctive

        guard let keyword = matchKeywords.first(where: { promptLower.contains($0) }) else {
            return "Only complete subtasks the user explicitly mentioned."
        }

        let negationPatterns = [
            "need to.*\\b\\w*\\(keyword)\\w*\\b", "still.*\\b\\w*\\(keyword)\\w*\\b",
            "haven'?t.*\\b\\w*\\(keyword)\\w*\\b", "not.*\\b\\w*\\(keyword)\\w*\\b.*yet",
            "\\b\\w*\\(keyword)\\w*\\b.*won'?t", "\\b\\w*\\(keyword)\\w*\\b.*can'?t",
            "\\b\\w*\\(keyword)\\w*\\b.*not available", "\\b\\w*\\(keyword)\\w*\\b.*unavailable",
            "\\b\\w*\\(keyword)\\w*\\b.*wasn'?t available", "\\b\\w*\\(keyword)\\w*\\b.*wasn'?t there",
            "\\b\\w*\\(keyword)\\w*\\b.*wasn'?t around", "\\b\\w*\\(keyword)\\w*\\b.*didn'?t show",
            "\\b\\w*\\(keyword)\\w*\\b.*delay", "\\b\\w*\\(keyword)\\w*\\b.*skip",
            "wait.*\\b\\w*\\(keyword)\\w*\\b", "not done", "isn'?t done", "aren'?t done"
        ]

        if promptLower.contains("not just") || promptLower.contains("not only") {
            return nil
        }

        for pattern in negationPatterns {
            let actualPattern = pattern.replacingOccurrences(of: "\\(keyword)", with: keyword)
            if let regex = try? NSRegularExpression(pattern: actualPattern),
               regex.firstMatch(in: promptLower, range: NSRange(promptLower.startIndex..., in: promptLower)) != nil {
                return "The user indicated this is NOT done, or delayed. Do NOT complete it. If they provided new info or delayed it, call updateItem and setStatus='open' instead."
            }
        }

        return nil
    }

    /// Returns a skip message if the main task is mentioned in a "not done" context.
    private func shouldSkipTaskCompletion(prompt: String, taskID: UUID?) async -> String? {
        guard let taskID,
              let tasks = try? await toolExec.storeVM.store.loadTasks(),
              let task = tasks.first(where: { $0.id == taskID }),
              task.subtasks.isEmpty else {
            return nil
        }

        let stopWords: Set<String> = [
            "the", "a", "an", "to", "with", "and", "or", "for", "in", "on",
            "at", "by", "of", "is", "it", "be", "do", "has", "was", "not",
        ]

        let promptLower = prompt.lowercased()
        let keywords = task.description.lowercased()
            .split(separator: " ")
            .map(String.init)
            .filter { $0.count > 2 && !stopWords.contains($0) }
            
        guard let keyword = keywords.first(where: { promptLower.contains($0) }) else {
            return nil
        }

        let negationPatterns = [
            "need to.*\\b\\w*\\(keyword)\\w*\\b", "still.*\\b\\w*\\(keyword)\\w*\\b",
            "haven'?t.*\\b\\w*\\(keyword)\\w*\\b", "not.*\\b\\w*\\(keyword)\\w*\\b.*yet",
            "\\b\\w*\\(keyword)\\w*\\b.*won'?t", "\\b\\w*\\(keyword)\\w*\\b.*can'?t",
            "\\b\\w*\\(keyword)\\w*\\b.*not available", "\\b\\w*\\(keyword)\\w*\\b.*unavailable",
            "\\b\\w*\\(keyword)\\w*\\b.*wasn'?t available", "\\b\\w*\\(keyword)\\w*\\b.*wasn'?t there",
            "\\b\\w*\\(keyword)\\w*\\b.*delay", "\\b\\w*\\(keyword)\\w*\\b.*skip",
            "wait.*\\b\\w*\\(keyword)\\w*\\b", "not done", "isn'?t done", "aren'?t done"
        ]

        if promptLower.contains("not just") || promptLower.contains("not only") {
            return nil
        }

        for pattern in negationPatterns {
            let actualPattern = pattern.replacingOccurrences(of: "\\(keyword)", with: keyword)
            if let regex = try? NSRegularExpression(pattern: actualPattern),
               regex.firstMatch(in: promptLower, range: NSRange(promptLower.startIndex..., in: promptLower)) != nil {
                return "The user indicated this is NOT done, or delayed. Do NOT complete it. If they provided new info or delayed it, call updateItem and setStatus='open' instead."
            }
        }
        return nil
    }

    /// When the model calls addTask but the prompt is actually about adding subtasks to an
    /// existing non-completed task (the new description overlaps with existing task keywords),
    /// redirect to addSubtask instead. Returns nil to allow normal addTask.
    private func redirectAddTaskToSubtask(newDesc: String, prompt: String) async -> String? {
        guard let tasks = try? await toolExec.storeVM.store.loadTasks() else { return nil }
        let activeTasks = tasks.filter { $0.status != .completed && $0.subtasks.isEmpty }
        guard !activeTasks.isEmpty else { return nil }

        let lower = prompt.lowercased()
        let requiresWords = ["requires", "needs", "need", "involves", "consists of", "entails"]
        guard requiresWords.contains(where: { lower.contains($0) }) else { return nil }

        let stopWords: Set<String> = ["the", "a", "an", "to", "with", "and", "or", "for",
                                      "in", "on", "at", "by", "of", "is", "it"]
        // Find the existing task whose keywords appear in the prompt
        guard let matchingTask = activeTasks.first(where: { task in
            let kws = task.description.lowercased()
                .split(separator: " ").map(String.init)
                .filter { $0.count > 2 && !stopWords.contains($0) }
            return kws.contains(where: { lower.contains($0) })
        }) else { return nil }

        // Extract the subtask steps from the prompt using "requires/needs ... then ..." pattern
        let stepPatterns = ["requires?\\s+(?:me\\s+to\\s+|us\\s+to\\s+)?", "needs?\\s+(?:me\\s+to\\s+|us\\s+to\\s+)?"]
        for pattern in stepPatterns {
            if let reqRange = lower.range(of: pattern, options: .regularExpression) {
                let rest = String(lower[reqRange.upperBound...])
                let steps = Self.splitOnThen(rest)
                if steps.count >= 2 {
                    var added: [String] = []
                    for step in steps {
                        let r = await executeTool(name: "addSubtask", arguments: [
                            "taskID": AnyCodable(matchingTask.id),
                            "subtaskDescription": AnyCodable(step),
                        ])
                        if !r.hasPrefix("Error") { added.append(step) }
                    }
                    if !added.isEmpty {
                        return "Added \(added.count) subtask(s) to '\(matchingTask.description)'."
                    }
                }
            }
        }

        // Also handle "with X and Y" patterns
        if let match = try? NSRegularExpression(pattern: "(\\w+) with (\\w+) and (?:with )?(\\w+)")
            .firstMatch(in: lower, range: NSRange(lower.startIndex..., in: lower)),
           let vr = Range(match.range(at: 1), in: lower),
           let r1 = Range(match.range(at: 2), in: lower),
           let r2 = Range(match.range(at: 3), in: lower) {
            let verb = String(lower[vr])
            let p1 = String(lower[r1])
            let p2 = String(lower[r2])
            let _ = await executeTool(name: "addSubtask", arguments: [
                "taskID": AnyCodable(matchingTask.id), "subtaskDescription": AnyCodable("\(verb) with \(p1)"),
            ])
            let _ = await executeTool(name: "addSubtask", arguments: [
                "taskID": AnyCodable(matchingTask.id), "subtaskDescription": AnyCodable("\(verb) with \(p2)"),
            ])
            return "Added subtasks for \(p1) and \(p2) to '\(matchingTask.description)'."
        }

        return nil
    }

    /// When the model calls updateItem on an already-completed task but the prompt
    /// indicates the user has new work to do, create a new task instead.
    private func convertUpdateOnCompletedToNewTask(taskID: UUID?, prompt: String, arguments: [String: AnyCodable]) async -> String? {
        let lower = prompt.lowercased()
        let newWorkPhrases = ["now i need", "also need", "need to start", "need to do",
                              "i need to", "i want to", "going to", "i should", "now i want"]
        guard newWorkPhrases.contains(where: { lower.contains($0) }) else { return nil }

        guard let taskID,
              let tasks = try? await toolExec.storeVM.store.loadTasks(),
              let task = tasks.first(where: { $0.id == taskID }),
              task.status == .completed else {
            return nil
        }

        let newDesc = ToolExecutor.stringValue(arguments["newDescription"]?.value) ?? prompt
        return try? await toolExec.execute(name: "addTask", arguments: [
            "taskDescription": newDesc,
        ] as [String: Any])
    }

    /// When the model calls updateItem but the prompt indicates the user completed
    /// something (e.g. "I talked with X"), convert to completeSubtask calls instead.
    private func convertUpdateToCompletion(taskID: UUID?, prompt: String, arguments: [String: AnyCodable]) async -> String? {
        let completionWords = ["talked", "spoke", "finished", "done with", "completed", "met with"]
        let promptLower = prompt.lowercased()

        guard completionWords.contains(where: { promptLower.contains($0) }) else {
            return nil
        }

        let updateWords = [
            "update", "change", "rename", "modify", "available", "until",
            "cover", "specifically", "actually", "instead", "needs to",
        ]
        if updateWords.contains(where: { promptLower.contains($0) }) {
            return nil
        }

        guard let taskID,
              let tasks = try? await toolExec.storeVM.store.loadTasks(),
              let task = tasks.first(where: { $0.id == taskID }),
              !task.subtasks.isEmpty else {
            return nil
        }

        var completed: [String] = []
        for sub in task.subtasks where sub.status != .completed {
            let args: [String: AnyCodable] = [
                "taskID": AnyCodable(taskID),
                "subtaskID": AnyCodable(sub.id),
            ]
            if await shouldSkipCompletion(prompt: prompt, arguments: args) == nil {
                let _ = await executeTool(name: "completeSubtask", arguments: args)
                completed.append(sub.description)
            }
        }

        return completed.isEmpty ? "No changes needed." : "Completed: \(completed.joined(separator: ", "))."
    }

    /// When the model calls updateItem on a task with no subtasks but the prompt
    /// mentions multiple people (e.g. "with X and Y"), convert to addSubtask calls.
    private func convertUpdateToSubtasks(taskID: UUID?, prompt: String, tasks: [TodoTask]) async -> String? {
        let lower = prompt.lowercased()

        let completionWords = ["talked", "spoke", "finished", "done with", "completed", "met with"]
        if completionWords.contains(where: { lower.contains($0) }) { return nil }

        guard let match = try? NSRegularExpression(pattern: "(\\w+) with (\\w+) and (?:with )?(\\w+)")
            .firstMatch(in: lower, range: NSRange(lower.startIndex..., in: lower)),
              let vr = Range(match.range(at: 1), in: lower),
              let r1 = Range(match.range(at: 2), in: lower),
              let r2 = Range(match.range(at: 3), in: lower) else {
            return nil
        }

        let resolvedID: UUID
        if let id = taskID {
            resolvedID = id
        } else if tasks.count == 1 {
            resolvedID = tasks[0].id
        } else if let first = tasks.first {
            resolvedID = first.id
        } else {
            return nil
        }
        guard let task = tasks.first(where: { $0.id == resolvedID }), task.subtasks.isEmpty else {
            return nil
        }

        let verb = String(lower[vr])
        let person1 = String(lower[r1])
        let person2 = String(lower[r2])

        let _ = await executeTool(name: "addSubtask", arguments: [
            "taskID": AnyCodable(resolvedID), "subtaskDescription": AnyCodable("\(verb) with \(person1)"),
        ])
        let _ = await executeTool(name: "addSubtask", arguments: [
            "taskID": AnyCodable(resolvedID), "subtaskDescription": AnyCodable("\(verb) with \(person2)"),
        ])
        return "Added subtasks for \(person1) and \(person2)."
    }

    /// After addTask creates a task without subtasks, extract subtasks from the prompt.
    private func autoAddSubtasksAfterCreate(prompt: String, taskID: UUID) async -> String? {
        let lower = prompt.lowercased()

        // Pattern: "verb with X and (with) Y"
        if let match = try? NSRegularExpression(pattern: "(\\w+) with (\\w+) and (?:with )?(\\w+)")
            .firstMatch(in: lower, range: NSRange(lower.startIndex..., in: lower)),
           let vr = Range(match.range(at: 1), in: lower),
           let r1 = Range(match.range(at: 2), in: lower),
           let r2 = Range(match.range(at: 3), in: lower) {
            let verb = String(lower[vr])
            let person1 = String(lower[r1])
            let person2 = String(lower[r2])
            let _ = await executeTool(name: "addSubtask", arguments: [
                "taskID": AnyCodable(taskID), "subtaskDescription": AnyCodable("\(verb) with \(person1)"),
            ])
            let _ = await executeTool(name: "addSubtask", arguments: [
                "taskID": AnyCodable(taskID), "subtaskDescription": AnyCodable("\(verb) with \(person2)"),
            ])
            return "Added subtasks for \(person1) and \(person2)."
        }

        // Pattern: "requires/needs me to X, then Y" or "first X, then Y"
        let stepPatterns = ["requires?\\s+(?:me\\s+to\\s+|us\\s+to\\s+)?", "needs?\\s+(?:me\\s+to\\s+|us\\s+to\\s+)?"]
        for pattern in stepPatterns {
            if let reqRange = lower.range(of: pattern, options: .regularExpression) {
                let rest = String(lower[reqRange.upperBound...])
                let steps = Self.splitOnThen(rest)
                if steps.count >= 2 {
                    for step in steps {
                        let _ = await executeTool(name: "addSubtask", arguments: [
                            "taskID": AnyCodable(taskID), "subtaskDescription": AnyCodable(step),
                        ])
                    }
                    return "Added \(steps.count) subtasks."
                }
            }
        }

        if lower.contains("first") && lower.contains("then") {
            var stepsStr = prompt
            if let dashRange = prompt.range(of: " — ") ?? prompt.range(of: " - ") {
                stepsStr = String(prompt[dashRange.upperBound...]).trimmingCharacters(in: .whitespaces)
            }
            let steps = stepsStr
                .replacingOccurrences(of: "first ", with: "", options: .caseInsensitive)
                .components(separatedBy: ", then ")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            if steps.count >= 2 {
                for step in steps {
                    let _ = await executeTool(name: "addSubtask", arguments: [
                        "taskID": AnyCodable(taskID), "subtaskDescription": AnyCodable(step),
                    ])
                }
                return "Added \(steps.count) subtasks."
            }
        }

        return nil
    }

    /// Fallback: when the model returns text-only and the task list is still empty
    /// (or all tasks are completed), parse the prompt to auto-create a task.
    private func autoCreateIfEmpty(prompt: String) async -> String? {
        guard let tasks = try? await toolExec.storeVM.store.loadTasks() else { return nil }
        // Fire when list is empty OR when every task is already completed
        let hasActiveTasks = tasks.contains { $0.status != .completed }
        guard tasks.isEmpty || !hasActiveTasks else { return nil }
        let lower = prompt.lowercased()
        if lower.contains("?") || lower.split(separator: " ").count < 4 { return nil }

        var createResult: String?

        // Pattern: "with X and (with) Y ... before Z"
        if let match = try? NSRegularExpression(pattern: "(\\w+) with (\\w+) and (?:with )?(\\w+)")
            .firstMatch(in: lower, range: NSRange(lower.startIndex..., in: lower)),
           let vr = Range(match.range(at: 1), in: lower),
           let r1 = Range(match.range(at: 2), in: lower),
           let r2 = Range(match.range(at: 3), in: lower) {

            let verb = String(lower[vr])
            let person1 = String(lower[r1])
            let person2 = String(lower[r2])

            var taskDesc = prompt
            if let beforeRange = lower.range(of: "before ") {
                let idx = prompt.index(prompt.startIndex, offsetBy: lower.distance(from: lower.startIndex, to: beforeRange.upperBound))
                taskDesc = String(prompt[idx...]).trimmingCharacters(in: .whitespaces)
            }

            createResult = try? await toolExec.execute(name: "addTask", arguments: [
                "taskDescription": taskDesc,
                "subtasks": ["\(verb) with \(person1)", "\(verb) with \(person2)"],
            ] as [String: Any])

        } else if lower.contains("first") && lower.contains("then") {
            // Pattern: "X — first Y, then Z, then W"
            var taskDesc = prompt
            var stepsStr = prompt
            if let dashRange = prompt.range(of: " — ") ?? prompt.range(of: " - ") {
                taskDesc = String(prompt[..<dashRange.lowerBound]).trimmingCharacters(in: .whitespaces)
                stepsStr = String(prompt[dashRange.upperBound...]).trimmingCharacters(in: .whitespaces)
            }
            let steps = stepsStr
                .replacingOccurrences(of: "first ", with: "", options: .caseInsensitive)
                .components(separatedBy: ", then ")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            if steps.count >= 2 {
                createResult = try? await toolExec.execute(name: "addTask", arguments: [
                    "taskDescription": taskDesc,
                    "subtasks": steps,
                ] as [String: Any])
            }
        } else {
            // Pattern: "requires/needs me to X, then Y" on a new task
            let stepPatterns = ["requires?\\s+(?:me\\s+to\\s+|us\\s+to\\s+)?", "needs?\\s+(?:me\\s+to\\s+|us\\s+to\\s+)?"]
            for pattern in stepPatterns {
                if let reqRange = lower.range(of: pattern, options: .regularExpression) {
                    let rest = String(lower[reqRange.upperBound...])
                    let steps = Self.splitOnThen(rest)
                    let taskDesc = String(lower[lower.startIndex..<reqRange.lowerBound])
                        .trimmingCharacters(in: .whitespaces)
                    if steps.count >= 2 && !taskDesc.isEmpty {
                        createResult = try? await toolExec.execute(name: "addTask", arguments: [
                            "taskDescription": taskDesc,
                            "subtasks": steps,
                        ] as [String: Any])
                        break
                    }
                }
            }
            
            // Pattern: "add tasks: A, B, C"
            if createResult == nil, let range = lower.range(of: "add tasks:") {
                let rest = String(lower[range.upperBound...])
                let tasks = rest.components(separatedBy: ",")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                if tasks.count > 1 {
                    for taskDesc in tasks {
                        let _ = try? await toolExec.execute(name: "addTask", arguments: [
                            "taskDescription": taskDesc
                        ] as [String: Any])
                    }
                    createResult = "Created \(tasks.count) tasks."
                }
            }
        }

        if createResult == nil {
            createResult = try? await toolExec.execute(name: "addTask", arguments: [
                "taskDescription": prompt,
            ] as [String: Any])
        }

        guard createResult != nil else { return nil }

        // If the user indicated they're starting this task right now, set it in_progress.
        let startingPhrases = ["i'm starting", "starting on", "started on", "working on",
                                "i started", "just started", "starting to", "working on the"]
        if startingPhrases.contains(where: { lower.contains($0) }),
           let allTasks = try? await toolExec.storeVM.store.loadTasks(),
           let newTask = allTasks.first {
            let _ = try? await toolExec.execute(name: "setStatus", arguments: [
                "taskID": newTask.id, "status": "in_progress",
            ] as [String: Any])
        }

        return createResult
    }

    /// When completeTask targets a task with subtasks, convert it to individual
    /// completeSubtask calls filtered by the user's prompt. Returns nil if the
    /// task has no subtasks (let the normal completeTask run).
    private func convertCompleteTask(taskID: UUID?, tasks: [TodoTask], prompt: String) async -> String? {
        guard let taskID,
              let task = tasks.first(where: { $0.id == taskID }),
              !task.subtasks.isEmpty else {
            return nil
        }

        var completed: [String] = []
        for sub in task.subtasks where sub.status != .completed {
            let args: [String: AnyCodable] = [
                "taskID": AnyCodable(taskID),
                "subtaskID": AnyCodable(sub.id),
            ]
            if await shouldSkipCompletion(prompt: prompt, arguments: args) == nil {
                let _ = await executeTool(name: "completeSubtask", arguments: args)
                completed.append(sub.description)
            }
        }

        if completed.isEmpty {
            return "No matching subtasks to complete."
        }
        return "Completed: \(completed.joined(separator: ", "))."
    }

    // MARK: - Step-parsing helper

    /// Splits a string like "talk with alon, then david, then write the fix" on ", then " / " then ".
    /// Also strips leading "first ".
    private static func splitOnThen(_ text: String) -> [String] {
        let cleaned = text
            .replacingOccurrences(of: "first ", with: "", options: .caseInsensitive)
        // Split on patterns like ", then ", " then ", " and then "
        var parts: [String] = [cleaned]
        for sep in [", then ", " then ", ", and then ", " and then "] {
            parts = parts.flatMap { $0.components(separatedBy: sep) }
        }
        return parts
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0.split(separator: " ").count <= 8 }
    }

    // MARK: - Content-embedded tool call parser

    /// Some Ollama models put tool call JSON in `content` instead of `tool_calls`.
    /// This parses both `{"name":…, "parameters":…}` and `{"name":…, "arguments":…}` shapes.
    private static func parseJSONToolCalls(from text: String) -> [OllamaToolCall]? {
        guard text.hasPrefix("{") || text.hasPrefix("["),
              let data = text.data(using: .utf8) else { return nil }

        func makeCall(from obj: [String: Any]) -> OllamaToolCall? {
            guard let name = obj["name"] as? String else { return nil }
            let rawArgs = (obj["parameters"] as? [String: Any])
                ?? (obj["arguments"] as? [String: Any])
                ?? [:]
            let args = rawArgs.mapValues { AnyCodable($0) }
            return OllamaToolCall(function: OllamaFunctionCall(name: name, arguments: args))
        }

        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let call = makeCall(from: obj) {
            return [call]
        }
        if let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            let calls = arr.compactMap { makeCall(from: $0) }
            return calls.isEmpty ? nil : calls
        }
        return nil
    }

    // MARK: - Tool definitions (Ollama format, same as old Go backend)

    private static let tools: [OllamaTool] = [
        OllamaTool(function: OllamaToolDef(
            name: "addTask",
            description: "Create a new task. When the user mentions multiple steps, people, or sub-items for one goal, include them in the subtasks array as strings.",
            parameters: .init(properties: [
                "taskDescription": .init(type: "string", description: "Main task description"),
                "subtasks": .init(type: "array", description: "List of subtask descriptions when there are multiple steps or people involved", items: .init(type: "string")),
            ], required: ["taskDescription"])
        )),
        OllamaTool(function: OllamaToolDef(
            name: "addSubtask",
            description: "Add a new subtask to an existing task. Do NOT use this for details about an existing subtask — use addSubSubtask for those.",
            parameters: .init(properties: [
                "taskID": .init(type: "string", description: "Parent task ID from the task list"),
                "subtaskDescription": .init(type: "string", description: "Description of the new subtask"),
                "subsubtasks": .init(type: "array", description: "Optional detailed steps inside this new subtask", items: .init(type: "string")),
            ], required: ["taskID", "subtaskDescription"])
        )),
        // Was missing: the prompt told the model to call addSubSubtask, but Ollama was never
        // given the tool, so it fell back to adding more subtasks instead.
        OllamaTool(function: OllamaToolDef(
            name: "addSubSubtask",
            description: "Add a sub-subtask (a detailed step) under an EXISTING subtask. Use when the user adds details, topics, or steps to something that is already a subtask.",
            parameters: .init(properties: [
                "taskID": .init(type: "string", description: "Parent task ID"),
                "subtaskID": .init(type: "string", description: "The existing subtask's ID"),
                "subsubtaskDescription": .init(type: "string", description: "Description of the new sub-subtask"),
            ], required: ["taskID", "subtaskID", "subsubtaskDescription"])
        )),
        OllamaTool(function: OllamaToolDef(
            name: "completeSubtask",
            description: "Mark a specific subtask as completed. Call this when the user says they finished or did a subtask.",
            parameters: .init(properties: [
                "taskID": .init(type: "string", description: "Parent task ID"),
                "subtaskID": .init(type: "string", description: "Subtask ID to mark as completed"),
            ], required: ["taskID", "subtaskID"])
        )),
        OllamaTool(function: OllamaToolDef(
            name: "completeTask",
            description: "Mark a task as completed. Only use for tasks without subtasks. If the task has subtasks, use completeSubtask for each one instead.",
            parameters: .init(properties: [
                "taskID": .init(type: "string", description: "Task ID to mark as completed"),
            ], required: ["taskID"])
        )),
        OllamaTool(function: OllamaToolDef(
            name: "updateItem",
            description: "Rewrite the text of a task, subtask, or sub-subtask. Use for renames or facts about the item itself (dates, availability). NOT for adding steps — new steps or topics under a subtask go in addSubSubtask.",
            parameters: .init(properties: [
                "taskID": .init(type: "string", description: "Task ID"),
                "subtaskID": .init(type: "string", description: "Subtask ID (omit when updating a task)"),
                "subsubtaskID": .init(type: "string", description: "Sub-subtask ID (only when updating a sub-subtask)"),
                "newDescription": .init(type: "string", description: "The complete new description text"),
            ], required: ["taskID", "newDescription"])
        )),
        OllamaTool(function: OllamaToolDef(
            name: "setStatus",
            description: "Change the status of a task, subtask, or sub-subtask. Use open for delayed/blocked items, in_progress for started items, completed for finished items.",
            parameters: .init(properties: [
                "taskID": .init(type: "string", description: "Task ID"),
                "subtaskID": .init(type: "string", description: "Subtask ID (omit when changing task status)"),
                "subsubtaskID": .init(type: "string", description: "Sub-subtask ID (only when changing a sub-subtask)"),
                "status": .init(type: "string", description: "New status: open, in_progress, or completed"),
            ], required: ["taskID", "status"])
        )),
        OllamaTool(function: OllamaToolDef(
            name: "searchTasks",
            description: "Search tasks by keywords. Use when you need to find a task not shown in CURRENT TASKS. Pass ticket IDs, names, or PR numbers as the query. Never call with an empty query.",
            parameters: .init(properties: [
                "query": .init(type: "string", description: "Free-text keywords to search (ticket ID, name, PR number, etc.)"),
            ], required: ["query"])
        )),
        OllamaTool(function: OllamaToolDef(
            name: "getStatus",
            description: "DISCOURAGED. Returns a large payload. Use searchTasks with keywords instead. Only call when the user explicitly asks for the entire list.",
            parameters: .init(properties: [:], required: [])
        )),
    ]
}

// MARK: - Ollama API types

private struct OllamaMessage: Codable {
    let role: String
    var content: String?
    var toolCalls: [OllamaToolCall]?

    enum CodingKeys: String, CodingKey {
        case role, content
        case toolCalls = "tool_calls"
    }
}

private struct OllamaToolCall: Codable {
    let function: OllamaFunctionCall
}

private struct OllamaFunctionCall: Codable {
    let name: String
    let arguments: [String: AnyCodable]
}

private struct OllamaChatRequest: Codable {
    let model: String
    let messages: [OllamaMessage]
    let tools: [OllamaTool]
    let stream: Bool
    /// Keeps model loaded between turns so follow-up prompts avoid cold-load stalls.
    let keepAlive: String
    /// Ollama's reasoning toggle. Omitted from the JSON when nil.
    let think: Bool?

    enum CodingKeys: String, CodingKey {
        case model, messages, tools, stream, think
        case keepAlive = "keep_alive"
    }
}

private struct OllamaChatResponse: Codable {
    let message: OllamaMessage
}

private struct OllamaTool: Codable {
    let type: String = "function"
    let function: OllamaToolDef
}

private struct OllamaToolDef: Codable {
    let name: String
    let description: String
    let parameters: OllamaParams
}

private struct OllamaParams: Codable {
    let type: String = "object"
    let properties: [String: OllamaParamProp]
    let required: [String]
}

private struct OllamaParamProp: Codable {
    let type: String
    let description: String
    var items: OllamaParamItems?
}

private struct OllamaParamItems: Codable {
    let type: String
}

// MARK: - AnyCodable helper for flexible JSON argument parsing

struct AnyCodable: Codable {
    let value: Any

    init(_ value: Any) { self.value = value }

    var stringValue: String? { value as? String }
    var intValue: Int? {
        if let i = value as? Int { return i }
        if let d = value as? Double { return Int(d) }
        if let s = value as? String { return Int(s) }
        return nil
    }
    var arrayValue: [String]? {
        (value as? [Any])?.compactMap { $0 as? String }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let i = try? container.decode(Int.self) { value = i }
        else if let d = try? container.decode(Double.self) { value = d }
        else if let s = try? container.decode(String.self) { value = s }
        else if let b = try? container.decode(Bool.self) { value = b }
        else if let arr = try? container.decode([AnyCodable].self) { value = arr.map(\.value) }
        else if let dict = try? container.decode([String: AnyCodable].self) { value = dict.mapValues(\.value) }
        else { value = NSNull() }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch value {
        case let i as Int: try container.encode(i)
        case let d as Double: try container.encode(d)
        case let s as String: try container.encode(s)
        case let b as Bool: try container.encode(b)
        default: try container.encodeNil()
        }
    }
}

// MARK: - Errors

enum OllamaError: LocalizedError {
    case invalidURL
    case apiError(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "Invalid Ollama URL"
        case .apiError(let msg): return "Ollama error: \(msg)"
        }
    }
}
