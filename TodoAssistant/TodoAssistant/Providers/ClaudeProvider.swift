import Foundation

actor ClaudeProvider: ModelProvider {
    nonisolated let kind = ModelProviderKind.claude
    private let toolExec: ToolExecutor
    private let apiKey: String
    private let model: String
    private let flog = FileLogger.shared

    private var conversationMessages: [[String: Any]] = []

    private static let maxIterations = 5
    // Hardcoded URL is known-valid; fatalError is appropriate for a programming error in source.
    private static let apiURL: URL = {
        guard let url = URL(string: "https://api.anthropic.com/v1/messages") else {
            fatalError("Hardcoded Anthropic API URL is invalid — this is a programming error.")
        }
        return url
    }()

    init(storeVM: TodoStoreViewModel, apiKey: String, model: String = "claude-sonnet-4-20250514") {
        self.toolExec = ToolExecutor(storeVM: storeVM)
        self.apiKey = apiKey
        self.model = model
    }

    var isAvailable: Bool {
        get async { !apiKey.isEmpty }
    }

    func respond(to prompt: String, todoContext: String) async throws -> String {
        if conversationMessages.isEmpty {
            flog.info("Claude: new conversation started", category: "Claude")
        }

        conversationMessages.append([
            "role": "user",
            "content": prompt,
        ])
        flog.info("Claude: user prompt: \(prompt.prefix(200))", category: "Claude")

        var messages = conversationMessages

        let system = Self.systemBlocks(todoContext: todoContext)

        for iteration in 0..<Self.maxIterations {
            let response = try await callAPI(messages: messages, system: system)

            guard let content = response["content"] as? [[String: Any]] else {
                throw ClaudeError.invalidResponse
            }

            let toolUseBlocks = content.filter { ($0["type"] as? String) == "tool_use" }

            if !toolUseBlocks.isEmpty {
                messages.append(["role": "assistant", "content": content])

                var toolResults: [[String: Any]] = []
                for block in toolUseBlocks {
                    guard let name = block["name"] as? String,
                          let toolUseID = block["id"] as? String else { continue }

                    nonisolated(unsafe) let input = block["input"] as? [String: Any] ?? [:]
                    flog.info("Claude: tool call [\(iteration+1)]: \(name)", category: "Claude")
                    let result: String
                    do {
                        result = try await toolExec.execute(name: name, arguments: input)
                    } catch {
                        result = "Error: \(error.localizedDescription)"
                    }
                    flog.info("Claude: tool result: \(result.prefix(120))", category: "Claude")

                    toolResults.append([
                        "type": "tool_result",
                        "tool_use_id": toolUseID,
                        "content": result,
                    ])
                }
                messages.append(["role": "user", "content": toolResults])
            } else {
                let textParts = content.compactMap { block -> String? in
                    guard (block["type"] as? String) == "text" else { return nil }
                    return block["text"] as? String
                }
                let text = textParts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                let finalText = text.isEmpty ? "Done." : text

                conversationMessages = messages
                conversationMessages.append([
                    "role": "assistant",
                    "content": content,
                ])
                flog.info("Claude: response (\(finalText.count) chars)", category: "Claude")
                return finalText
            }
        }

        return "I had trouble processing that. Please try again."
    }

    func resetSession() async {
        conversationMessages = []
        flog.info("Claude: session reset", category: "Claude")
    }

    // MARK: - Anthropic API call

    private static func systemBlocks(todoContext: String) -> [[String: Any]] {
        [
            [
                "type": "text",
                "text": SystemPrompt.staticRules,
                "cache_control": ["type": "ephemeral"],
            ],
            [
                "type": "text",
                "text": SystemPrompt.dynamicContext(todoContext: todoContext),
            ],
        ]
    }

    private func callAPI(messages: [[String: Any]], system: [[String: Any]]) async throws -> [String: Any] {
        var request = URLRequest(url: Self.apiURL)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 120

        let body: [String: Any] = [
            "model": model,
            "max_tokens": 1024,
            "system": system,
            "messages": messages,
            "tools": ToolSchemas.claude,
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, httpResponse) = try await URLSession.shared.data(for: request)
        guard let status = (httpResponse as? HTTPURLResponse)?.statusCode, (200...299).contains(status) else {
            let text = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw ClaudeError.apiError(text)
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ClaudeError.invalidResponse
        }
        return json
    }
}

// MARK: - Errors

enum ClaudeError: LocalizedError {
    case apiError(String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .apiError(let msg): return "Claude API error: \(msg)"
        case .invalidResponse: return "Invalid response from Claude API"
        }
    }
}
