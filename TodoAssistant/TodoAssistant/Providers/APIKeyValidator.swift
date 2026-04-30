import Foundation

enum APIKeyStatus: Equatable {
    case unchecked
    case checking
    case valid
    case invalid(String)
}

/// Validates API keys by making lightweight calls to each provider's endpoint.
struct APIKeyValidator {

    static func validate(provider: ModelProviderKind, settings: ProviderSettings) async -> APIKeyStatus {
        switch provider {
        case .foundationModels:
            return .valid

        case .openAI:
            return await validateBearer(
                url: "https://api.openai.com/v1/models",
                apiKey: settings.openAIAPIKey
            )

        case .claude:
            return await validateClaude(apiKey: settings.claudeAPIKey)

        case .gemini:
            return await validateGemini(apiKey: settings.geminiAPIKey)

        case .groq:
            return await validateBearer(
                url: "https://api.groq.com/openai/v1/models",
                apiKey: settings.groqAPIKey
            )

        case .ollama:
            return await validateOllama(baseURL: settings.ollamaBaseURL)

        case .openAICompatible:
            return await validateBearer(
                url: "\(settings.customBaseURL)/models",
                apiKey: settings.customAPIKey
            )
        }
    }

    // MARK: - Bearer token endpoints (OpenAI, Groq, custom)

    private static func validateBearer(url: String, apiKey: String) async -> APIKeyStatus {
        guard !apiKey.isEmpty else { return .invalid("API key is empty") }
        guard let url = URL(string: url) else { return .invalid("Invalid URL") }

        var request = URLRequest(url: url)
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 10

        do {
            let (data, resp) = try await URLSession.shared.data(for: request)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if (200...299).contains(code) { return .valid }
            if code == 401 || code == 403 { return .invalid("Invalid API key") }
            let body = String(data: data, encoding: .utf8) ?? ""
            return .invalid("HTTP \(code): \(body.prefix(120))")
        } catch {
            return .invalid(error.localizedDescription)
        }
    }

    // MARK: - Claude (x-api-key header)

    private static func validateClaude(apiKey: String) async -> APIKeyStatus {
        guard !apiKey.isEmpty else { return .invalid("API key is empty") }
        guard let url = URL(string: "https://api.anthropic.com/v1/models") else {
            return .invalid("Invalid URL")
        }

        var request = URLRequest(url: url)
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.timeoutInterval = 10

        do {
            let (data, resp) = try await URLSession.shared.data(for: request)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if (200...299).contains(code) { return .valid }
            if code == 401 || code == 403 { return .invalid("Invalid API key") }
            let body = String(data: data, encoding: .utf8) ?? ""
            return .invalid("HTTP \(code): \(body.prefix(120))")
        } catch {
            return .invalid(error.localizedDescription)
        }
    }

    // MARK: - Gemini (query parameter key)

    private static func validateGemini(apiKey: String) async -> APIKeyStatus {
        guard !apiKey.isEmpty else { return .invalid("API key is empty") }
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models?key=\(apiKey)") else {
            return .invalid("Invalid URL")
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 10

        do {
            let (data, resp) = try await URLSession.shared.data(for: request)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if (200...299).contains(code) { return .valid }
            if code == 400 || code == 403 { return .invalid("Invalid API key") }
            let body = String(data: data, encoding: .utf8) ?? ""
            return .invalid("HTTP \(code): \(body.prefix(120))")
        } catch {
            return .invalid(error.localizedDescription)
        }
    }

    // MARK: - Ollama (local server reachability)

    private static func validateOllama(baseURL: String) async -> APIKeyStatus {
        guard let url = URL(string: "\(baseURL)/api/tags") else { return .invalid("Invalid URL") }

        var request = URLRequest(url: url)
        request.timeoutInterval = 5

        do {
            let (_, resp) = try await URLSession.shared.data(for: request)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 200 { return .valid }
            return .invalid("Server returned HTTP \(code)")
        } catch {
            return .invalid("Cannot reach Ollama server")
        }
    }
}
