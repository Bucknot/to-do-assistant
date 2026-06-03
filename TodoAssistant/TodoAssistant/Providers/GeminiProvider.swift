import Foundation

actor GeminiProvider: ModelProvider {
    nonisolated let kind = ModelProviderKind.gemini
    private let toolExec: ToolExecutor
    private let apiKey: String
    private let model: String
    private let flog = FileLogger.shared

    private var conversationContents: [[String: Any]] = []

    private static let maxIterations = 5
    private static let baseURL = "https://generativelanguage.googleapis.com/v1beta/models"

    init(storeVM: TodoStoreViewModel, apiKey: String, model: String = "gemini-2.0-flash") {
        self.toolExec = ToolExecutor(storeVM: storeVM)
        self.apiKey = apiKey
        self.model = model
    }

    var isAvailable: Bool {
        get async { !apiKey.isEmpty }
    }

    func respond(to prompt: String, todoContext: String) async throws -> String {
        if conversationContents.isEmpty {
            flog.info("Gemini: new conversation started", category: "Gemini")
        }

        conversationContents.append([
            "role": "user",
            "parts": [["text": prompt]],
        ])
        flog.info("Gemini: user prompt: \(prompt.prefix(200))", category: "Gemini")

        var contents = conversationContents

        for iteration in 0..<Self.maxIterations {
            let response = try await callAPI(contents: contents, todoContext: todoContext)

            guard let candidates = response["candidates"] as? [[String: Any]],
                  let firstCandidate = candidates.first,
                  let content = firstCandidate["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]] else {
                throw GeminiError.invalidResponse
            }

            let functionCalls = parts.compactMap { part -> (String, [String: Any])? in
                guard let fc = part["functionCall"] as? [String: Any],
                      let name = fc["name"] as? String else { return nil }
                let args = fc["args"] as? [String: Any] ?? [:]
                return (name, args)
            }

            if !functionCalls.isEmpty {
                contents.append([
                    "role": "model",
                    "parts": parts,
                ])

                var responseParts: [[String: Any]] = []
                for (name, rawArgs) in functionCalls {
                    nonisolated(unsafe) let args = rawArgs
                    flog.info("Gemini: tool call [\(iteration+1)]: \(name)", category: "Gemini")
                    let result: String
                    do {
                        result = try await toolExec.execute(name: name, arguments: args)
                    } catch {
                        result = "Error: \(error.localizedDescription)"
                    }
                    flog.info("Gemini: tool result: \(result.prefix(120))", category: "Gemini")

                    responseParts.append([
                        "functionResponse": [
                            "name": name,
                            "response": ["result": result],
                        ] as [String: Any],
                    ])
                }
                contents.append([
                    "role": "user",
                    "parts": responseParts,
                ])
            } else {
                let textParts = parts.compactMap { $0["text"] as? String }
                let text = textParts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                let finalText = text.isEmpty ? "Done." : text

                conversationContents = contents
                conversationContents.append([
                    "role": "model",
                    "parts": parts,
                ])
                flog.info("Gemini: response (\(finalText.count) chars)", category: "Gemini")
                return finalText
            }
        }

        return "I had trouble processing that. Please try again."
    }

    func resetSession() async {
        conversationContents = []
        flog.info("Gemini: session reset", category: "Gemini")
    }

    // MARK: - Gemini API call

    private func callAPI(contents: [[String: Any]], todoContext: String) async throws -> [String: Any] {
        guard let url = URL(string: "\(Self.baseURL)/\(model):generateContent?key=\(apiKey)") else {
            throw GeminiError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 120

        var body: [String: Any] = [
            "contents": contents,
            "systemInstruction": [
                "parts": [["text": SystemPrompt.build(todoContext: todoContext)]],
            ] as [String: Any],
            "tools": [
                ["functionDeclarations": ToolSchemas.gemini],
            ],
        ]
        if model.contains("2.5") {
            body["generationConfig"] = [
                "thinkingConfig": ["thinkingBudget": 0],
            ]
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, httpResponse) = try await URLSession.shared.data(for: request)
        guard let status = (httpResponse as? HTTPURLResponse)?.statusCode, (200...299).contains(status) else {
            let text = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw GeminiError.apiError(text)
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw GeminiError.invalidResponse
        }
        return json
    }
}

// MARK: - Errors

enum GeminiError: LocalizedError {
    case invalidURL
    case apiError(String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "Invalid Gemini API URL"
        case .apiError(let msg): return "Gemini API error: \(msg)"
        case .invalidResponse: return "Invalid response from Gemini API"
        }
    }
}
