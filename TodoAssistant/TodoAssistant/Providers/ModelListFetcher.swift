import Foundation

/// Fetches the list of available models from each provider API.
///
/// All methods return `[]` on any failure so callers can treat an empty result
/// as "use the hardcoded fallback list" without breaking the UI.
struct ModelListFetcher {

    static func fetchModels(for provider: ModelProviderKind, settings: ProviderSettings) async -> [String] {
        switch provider {
        case .openAI:
            return await fetchOpenAICompatible(
                baseURL: "https://api.openai.com/v1",
                apiKey: settings.openAIAPIKey
            )
        case .groq:
            return await fetchOpenAICompatible(
                baseURL: "https://api.groq.com/openai/v1",
                apiKey: settings.groqAPIKey
            )
        case .openAICompatible:
            return await fetchOpenAICompatible(
                baseURL: settings.customBaseURL,
                apiKey: settings.customAPIKey
            )
        case .claude:
            return await fetchClaude(apiKey: settings.claudeAPIKey)
        case .gemini:
            return await fetchGemini(apiKey: settings.geminiAPIKey)
        case .ollama:
            // Ollama model list is handled by OllamaManager; return empty here.
            return []
        case .foundationModels:
            return []
        }
    }

    // MARK: - OpenAI-compatible: GET {base}/models → data[].id

    private static func fetchOpenAICompatible(baseURL: String, apiKey: String) async -> [String] {
        guard !apiKey.isEmpty,
              let url = URL(string: "\(baseURL)/models") else { return [] }

        var request = URLRequest(url: url)
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 10

        guard let (data, resp) = try? await URLSession.shared.data(for: request),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = json["data"] as? [[String: Any]] else { return [] }

        return items.compactMap { $0["id"] as? String }.sorted()
    }

    // MARK: - Claude: GET /v1/models with x-api-key → data[].id

    private static func fetchClaude(apiKey: String) async -> [String] {
        guard !apiKey.isEmpty,
              let url = URL(string: "https://api.anthropic.com/v1/models") else { return [] }

        var request = URLRequest(url: url)
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.timeoutInterval = 10

        guard let (data, resp) = try? await URLSession.shared.data(for: request),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = json["data"] as? [[String: Any]] else { return [] }

        return items.compactMap { $0["id"] as? String }.sorted()
    }

    // MARK: - Gemini: GET /v1beta/models?key=KEY → models[].name

    private static func fetchGemini(apiKey: String) async -> [String] {
        guard !apiKey.isEmpty,
              let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models?key=\(apiKey)") else { return [] }

        var request = URLRequest(url: url)
        request.timeoutInterval = 10

        guard let (data, resp) = try? await URLSession.shared.data(for: request),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = json["models"] as? [[String: Any]] else { return [] }

        return items.compactMap { $0["name"] as? String }.sorted()
    }
}
