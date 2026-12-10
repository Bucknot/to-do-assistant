import Foundation

// MARK: - Provider types

enum ModelProviderKind: String, CaseIterable, Identifiable {
    case foundationModels = "local"
    case openAI = "openai"
    case claude = "claude"
    case gemini = "gemini"
    case groq = "groq"
    case ollama = "ollama"
    case openAICompatible = "openai_compatible"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .foundationModels: return "Apple Intelligence"
        case .openAI: return "OpenAI"
        case .claude: return "Claude (Anthropic)"
        case .gemini: return "Gemini (Google)"
        case .groq: return "Groq"
        case .ollama: return "Ollama (Local)"
        case .openAICompatible: return "OpenAI-Compatible"
        }
    }

    var requiresAPIKey: Bool {
        switch self {
        case .foundationModels, .ollama: return false
        default: return true
        }
    }

    var hasFreeTier: Bool {
        switch self {
        case .gemini, .groq: return true
        default: return false
        }
    }
}

// MARK: - Provider Errors

enum ProviderError: LocalizedError {
    case invalidBaseURL(String)

    var errorDescription: String? {
        switch self {
        case .invalidBaseURL(let url):
            return "Invalid base URL '\(url)'. Please check your custom endpoint setting."
        }
    }
}

// MARK: - Protocol

protocol ModelProvider: AnyObject, Sendable {
    var kind: ModelProviderKind { get }
    var isAvailable: Bool { get async }
    func respond(to prompt: String, todoContext: String) async throws -> String
    func resetSession() async
}

// MARK: - Settings persisted via UserDefaults / Keychain

@MainActor
final class ProviderSettings: ObservableObject {
    static let shared = ProviderSettings()

    @Published var selectedProvider: ModelProviderKind {
        didSet { UserDefaults.standard.set(selectedProvider.rawValue, forKey: "selectedProvider") }
    }

    // OpenAI — API key stored in Keychain; non-sensitive settings in UserDefaults
    var openAIAPIKey: String {
        get { KeychainStore.get("openAIAPIKey") }
        set { objectWillChange.send(); KeychainStore.set(newValue, for: "openAIAPIKey") }
    }
    @Published var openAIModel: String {
        didSet { UserDefaults.standard.set(openAIModel, forKey: "openAIModel") }
    }

    // Claude — API key stored in Keychain
    var claudeAPIKey: String {
        get { KeychainStore.get("claudeAPIKey") }
        set { objectWillChange.send(); KeychainStore.set(newValue, for: "claudeAPIKey") }
    }
    @Published var claudeModel: String {
        didSet { UserDefaults.standard.set(claudeModel, forKey: "claudeModel") }
    }

    // Gemini — API key stored in Keychain
    var geminiAPIKey: String {
        get { KeychainStore.get("geminiAPIKey") }
        set { objectWillChange.send(); KeychainStore.set(newValue, for: "geminiAPIKey") }
    }
    @Published var geminiModel: String {
        didSet { UserDefaults.standard.set(geminiModel, forKey: "geminiModel") }
    }

    // Groq — API key stored in Keychain
    var groqAPIKey: String {
        get { KeychainStore.get("groqAPIKey") }
        set { objectWillChange.send(); KeychainStore.set(newValue, for: "groqAPIKey") }
    }
    @Published var groqModel: String {
        didSet { UserDefaults.standard.set(groqModel, forKey: "groqModel") }
    }

    // Ollama — no API key needed
    @Published var ollamaBaseURL: String {
        didSet { UserDefaults.standard.set(ollamaBaseURL, forKey: "ollamaBaseURL") }
    }
    @Published var ollamaModel: String {
        didSet { UserDefaults.standard.set(ollamaModel, forKey: "ollamaModel") }
    }
    @Published var ollamaAutoStart: Bool {
        didSet { UserDefaults.standard.set(ollamaAutoStart, forKey: "ollamaAutoStart") }
    }
    /// Lets reasoning models (Qwen 3, DeepSeek-R1, …) "think" before answering. Off by
    /// default: on a local model it costs ~500–1000 hidden tokens per turn (5–10s each)
    /// for little gain on simple task edits.
    @Published var ollamaThinking: Bool {
        didSet { UserDefaults.standard.set(ollamaThinking, forKey: "ollamaThinking") }
    }

    // OpenAI-Compatible (custom) — API key stored in Keychain
    @Published var customBaseURL: String {
        didSet { UserDefaults.standard.set(customBaseURL, forKey: "customBaseURL") }
    }
    var customAPIKey: String {
        get { KeychainStore.get("customAPIKey") }
        set { objectWillChange.send(); KeychainStore.set(newValue, for: "customAPIKey") }
    }
    @Published var customModel: String {
        didSet { UserDefaults.standard.set(customModel, forKey: "customModel") }
    }

    // Link rules
    @Published var linkRules: [LinkRule] {
        didSet {
            if let data = try? JSONEncoder().encode(linkRules) {
                UserDefaults.standard.set(data, forKey: "linkRules")
            }
        }
    }

    // Model lists fetched from provider APIs after key validation.
    @Published var availableModels: [ModelProviderKind: [String]] = [:]

    /// Fetches the available model list for the given provider in the background.
    /// Results are delivered on @MainActor; failures produce an empty list (no-op).
    func refreshModels(for provider: ModelProviderKind) {
        Task { @MainActor in
            let models = await ModelListFetcher.fetchModels(for: provider, settings: self)
            if !models.isEmpty {
                self.availableModels[provider] = models
            }
        }
    }

    // Global / local shortcuts (see HotkeyConfig)
    @Published var showPanelHotkey: HotkeyConfig {
        didSet {
            Self.persistHotkey(showPanelHotkey, key: Self.hotkeyShowPanelKey)
            NotificationCenter.default.post(name: .showPanelHotkeyDidChange, object: nil)
        }
    }

    @Published var clearConversationHotkey: HotkeyConfig {
        didSet {
            Self.persistHotkey(clearConversationHotkey, key: Self.hotkeyClearConversationKey)
        }
    }

    private static let hotkeyShowPanelKey = "hotkeyShowPanel"
    private static let hotkeyClearConversationKey = "hotkeyClearConversation"

    private init() {
        let d = UserDefaults.standard
        let raw = d.string(forKey: "selectedProvider") ?? ModelProviderKind.foundationModels.rawValue
        // Migrate old "chatgpt" key to "openai"
        let mapped = raw == "chatgpt" ? ModelProviderKind.openAI.rawValue : raw
        self.selectedProvider = ModelProviderKind(rawValue: mapped) ?? .foundationModels

        // Non-sensitive settings stay in UserDefaults
        self.openAIModel   = d.string(forKey: "openAIModel") ?? "gpt-4o"
        self.claudeModel   = d.string(forKey: "claudeModel") ?? "claude-sonnet-4-20250514"
        self.geminiModel   = d.string(forKey: "geminiModel") ?? "gemini-2.0-flash"
        self.groqModel     = d.string(forKey: "groqModel") ?? "llama-3.1-8b-instant"
        self.ollamaBaseURL = d.string(forKey: "ollamaBaseURL") ?? "http://127.0.0.1:11434"
        self.ollamaModel   = d.string(forKey: "ollamaModel") ?? "llama3.2"
        self.ollamaAutoStart = d.bool(forKey: "ollamaAutoStart")
        self.ollamaThinking = d.bool(forKey: "ollamaThinking")
        self.customBaseURL = d.string(forKey: "customBaseURL") ?? "https://api.example.com/v1"
        self.customModel   = d.string(forKey: "customModel") ?? ""

        // Migrate legacy UserDefaults API keys → Keychain. Check UserDefaults first so we avoid
        // Keychain round-trips on every launch after migration (reduces unlock prompts).
        let apiKeyNames = ["openAIAPIKey", "claudeAPIKey", "geminiAPIKey", "groqAPIKey", "customAPIKey"]
        for keyName in apiKeyNames {
            guard let existing = d.string(forKey: keyName), !existing.isEmpty else { continue }
            if KeychainStore.get(keyName).isEmpty {
                KeychainStore.set(existing, for: keyName)
                d.removeObject(forKey: keyName)
            }
        }

        if let data = d.data(forKey: "linkRules") {
            do {
                self.linkRules = try JSONDecoder().decode([LinkRule].self, from: data)
            } catch {
                FileLogger.shared.error("Failed to decode linkRules: \(error)", category: "Settings")
                self.linkRules = []
            }
        } else {
            self.linkRules = []
        }

        self.showPanelHotkey = Self.loadHotkey(
            key: Self.hotkeyShowPanelKey,
            default: .defaultShowPanel
        )
        self.clearConversationHotkey = Self.loadHotkey(
            key: Self.hotkeyClearConversationKey,
            default: .defaultClearConversation
        )
    }

    private static func loadHotkey(key: String, default def: HotkeyConfig) -> HotkeyConfig {
        let d = UserDefaults.standard
        guard let data = d.data(forKey: key),
              let cfg = try? JSONDecoder().decode(HotkeyConfig.self, from: data) else {
            persistHotkey(def, key: key)
            return def
        }
        return cfg
    }

    private static func persistHotkey(_ cfg: HotkeyConfig, key: String) {
        if let data = try? JSONEncoder().encode(cfg) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
