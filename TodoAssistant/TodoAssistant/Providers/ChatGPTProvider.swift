import Foundation

/// Provider for any OpenAI-compatible chat completions API.
/// Powers OpenAI, Groq, and user-configured custom endpoints.
actor ChatGPTProvider: ModelProvider {
    nonisolated let kind: ModelProviderKind
    private let toolExec: ToolExecutor
    private let apiKey: String
    private let model: String
    private let apiURL: URL
    private let flog = FileLogger.shared
    /// Non-nil when the caller supplied an un-parseable base URL; respond() will throw this immediately.
    private let initError: ProviderError?

    private var conversationMessages: [[String: Any]] = []

    private static let maxIterations = 5

    init(storeVM: TodoStoreViewModel, apiKey: String, model: String = "gpt-4o",
         baseURL: String = "https://api.openai.com/v1", kind: ModelProviderKind = .openAI) {
        self.toolExec = ToolExecutor(storeVM: storeVM)
        self.apiKey = apiKey
        self.model = model
        self.kind = kind
        if let url = URL(string: "\(baseURL)/chat/completions") {
            self.apiURL = url
            self.initError = nil
        } else {
            // Placeholder URL — respond() throws initError before any network call is made.
            self.apiURL = URL(fileURLWithPath: "/dev/null")
            self.initError = .invalidBaseURL(baseURL)
        }
    }

    var isAvailable: Bool {
        get async { !apiKey.isEmpty }
    }

    func respond(to prompt: String, todoContext: String) async throws -> String {
        if let err = initError { throw err }
        let systemMsg: [String: Any] = ["role": "system", "content": SystemPrompt.build(todoContext: todoContext)]
        if conversationMessages.isEmpty {
            conversationMessages = [systemMsg]
            flog.info("\(kind.rawValue): new conversation started", category: kind.rawValue)
        } else {
            conversationMessages[0] = systemMsg
        }

        conversationMessages.append(["role": "user", "content": prompt])
        flog.info("\(kind.rawValue): user prompt: \(prompt.prefix(200))", category: kind.rawValue)

        var messages = conversationMessages

        for iteration in 0..<Self.maxIterations {
            let response = try await callAPI(messages: messages, iteration: iteration)

            guard let choice = (response["choices"] as? [[String: Any]])?.first,
                  let message = choice["message"] as? [String: Any] else {
                throw ChatGPTError.invalidResponse
            }

            if let toolCalls = message["tool_calls"] as? [[String: Any]], !toolCalls.isEmpty {
                messages.append(Self.messageDict(from: message))

                for tc in toolCalls {
                    guard let function = tc["function"] as? [String: Any],
                          let name = function["name"] as? String,
                          let argsString = function["arguments"] as? String,
                          let tcID = tc["id"] as? String else { continue }

                    flog.info("\(kind.rawValue): tool call [\(iteration+1)]: \(name)", category: kind.rawValue)
                    let result = await executeTool(name: name, argumentsJSON: argsString)
                    if result.count > 1500 {
                        flog.warn("\(kind.rawValue): large tool result (\(result.count) chars) from \(name)", category: kind.rawValue)
                    }
                    flog.info("\(kind.rawValue): tool result: \(result.prefix(120))", category: kind.rawValue)
                    messages.append([
                        "role": "tool",
                        "tool_call_id": tcID,
                        "content": result,
                    ])
                }
            } else {
                let content = message["content"] as? String ?? "Done."
                conversationMessages = messages
                conversationMessages.append(["role": "assistant", "content": content])
                flog.info("\(kind.rawValue): response (\(content.count) chars)", category: kind.rawValue)
                return content
            }
        }

        return "I had trouble processing that. Please try again."
    }

    func resetSession() async {
        conversationMessages = []
        flog.info("\(kind.rawValue): session reset", category: kind.rawValue)
    }

    // MARK: - OpenAI API call

    private static let maxRetryWait: TimeInterval = 60

    private func callAPI(messages: [[String: Any]], iteration: Int = 0) async throws -> [String: Any] {
        var request = URLRequest(url: apiURL)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 120

        let body: [String: Any] = [
            "model": model,
            "messages": messages,
            "tools": ToolSchemas.openAI,
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        var delay: TimeInterval = 5
        while true {
            let t0 = CFAbsoluteTimeGetCurrent()
            let (data, httpResponse) = try await URLSession.shared.data(for: request)
            let elapsed = CFAbsoluteTimeGetCurrent() - t0
            let status = (httpResponse as? HTTPURLResponse)?.statusCode ?? 0

            if status == 429 {
                // Honour Retry-After header if present, else use exponential back-off
                let retryAfter: TimeInterval
                if let header = (httpResponse as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After"),
                   let seconds = TimeInterval(header) {
                    retryAfter = seconds
                } else {
                    retryAfter = delay
                }

                let wait = min(retryAfter, Self.maxRetryWait)
                flog.info("\(kind.rawValue): 429 rate-limited – retrying in \(Int(wait))s", category: kind.rawValue)
                print("    ⏳ Rate limited (429) – waiting \(Int(wait))s…")
                try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                delay = min(delay * 2, Self.maxRetryWait)
                continue
            }

            guard (200...299).contains(status) else {
                let text = String(data: data, encoding: .utf8) ?? "Unknown error"
                throw ChatGPTError.apiError(text)
            }
            flog.info(
                String(format: "%@: chat/completions round %d done in %.2fs (%d messages in, %d bytes out)",
                       kind.rawValue, iteration + 1, elapsed, messages.count, data.count),
                category: kind.rawValue
            )
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw ChatGPTError.invalidResponse
            }
            return json
        }
    }

    // MARK: - Tool execution

    private func executeTool(name: String, argumentsJSON: String) async -> String {
        guard let data = argumentsJSON.data(using: .utf8),
              let args = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return "Error: Invalid arguments JSON."
        }
        do {
            return try await toolExec.execute(name: name, arguments: args)
        } catch {
            return "Error: \(error.localizedDescription)"
        }
    }

    private static func messageDict(from msg: [String: Any]) -> [String: Any] {
        var dict: [String: Any] = ["role": msg["role"] ?? "assistant"]
        if let content = msg["content"] { dict["content"] = content }
        if let toolCalls = msg["tool_calls"] { dict["tool_calls"] = toolCalls }
        return dict
    }
}

// MARK: - Errors

enum ChatGPTError: LocalizedError {
    case apiError(String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .apiError(let msg): return "API error: \(msg)"
        case .invalidResponse: return "Invalid response from API"
        }
    }
}
