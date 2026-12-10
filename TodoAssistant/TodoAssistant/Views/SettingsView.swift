import SwiftUI
import FoundationModels

struct SettingsView: View {
    @ObservedObject var settings: ProviderSettings
    @ObservedObject var ollamaManager: OllamaManager = .shared
    @Environment(\.dismiss) private var dismiss
    @State private var validationStatus: APIKeyStatus = .unchecked

    private enum ShortcutRecordTarget { case showPanel, clearChat }

    @State private var recordingShortcut: ShortcutRecordTarget?
    @State private var hotkeyConflictMessage = ""
    @State private var showHotkeyConflict = false

    // Link rule editor state
    @State private var editorPresented = false
    @State private var editorDraft = LinkRule(name: "", pattern: "", urlTemplate: "")
    @State private var editorOriginalID: UUID? = nil

    var body: some View {
        VStack(spacing: 0) {
            TabView {
                generalTab
                    .tabItem { Label("General", systemImage: "gearshape") }

                modelTab
                    .tabItem { Label("AI Model", systemImage: "sparkles") }
            }

            Divider()

            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 460, height: 540)
        .onChange(of: settings.selectedProvider) { _, _ in
            validationStatus = .unchecked
        }
        .sheet(isPresented: $editorPresented) {
            LinkRuleEditorView(
                rule: $editorDraft,
                isNew: editorOriginalID == nil,
                onSave: {
                    if let originalID = editorOriginalID {
                        var rules = settings.linkRules
                        if let idx = rules.firstIndex(where: { $0.id == originalID }) {
                            rules[idx] = editorDraft
                            settings.linkRules = rules
                        }
                    } else {
                        settings.linkRules.append(editorDraft)
                    }
                    editorPresented = false
                },
                onCancel: {
                    editorPresented = false
                }
            )
        }
        .alert("Shortcut conflict", isPresented: $showHotkeyConflict) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(hotkeyConflictMessage)
        }
    }

    // MARK: - Tabs

    private var generalTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                keyboardShortcutsSection
                Divider()
                linkRulesSection
            }
            .padding(20)
        }
    }

    private var modelTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                providerPicker
                Divider()
                providerConfigSection
            }
            .padding(20)
        }
    }

    // MARK: - Keyboard shortcuts

    private var keyboardShortcutsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Keyboard shortcuts")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)

            Text("Show / hide works everywhere. Clear conversation works when the chat field is focused (letter and number keys only).")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 6) {
                Text("Show or hide assistant")
                    .font(.system(size: 12, weight: .semibold))
                HotkeyRecorderRow(
                    config: $settings.showPanelHotkey,
                    isRecording: Binding(
                        get: { recordingShortcut == .showPanel },
                        set: { newVal in
                            if !newVal, recordingShortcut == .showPanel { recordingShortcut = nil }
                        }
                    ),
                    onRecord: { kc, mf in recordShowPanelHotkey(keyCode: kc, modifierFlags: mf) },
                    onStartRecording: { recordingShortcut = .showPanel },
                    onCancelRecording: {
                        if recordingShortcut == .showPanel { recordingShortcut = nil }
                    }
                )
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Clear conversation")
                    .font(.system(size: 12, weight: .semibold))
                HotkeyRecorderRow(
                    config: $settings.clearConversationHotkey,
                    isRecording: Binding(
                        get: { recordingShortcut == .clearChat },
                        set: { newVal in
                            if !newVal, recordingShortcut == .clearChat { recordingShortcut = nil }
                        }
                    ),
                    onRecord: { kc, mf in recordClearChatHotkey(keyCode: kc, modifierFlags: mf) },
                    onStartRecording: { recordingShortcut = .clearChat },
                    onCancelRecording: {
                        if recordingShortcut == .clearChat { recordingShortcut = nil }
                    }
                )
                if !settings.clearConversationHotkey.canUseAsChatLocalShortcut {
                    Label(
                        "Choose a letter or number key so the shortcut works in chat.",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                }
            }
        }
    }

    private func recordShowPanelHotkey(keyCode: UInt32, modifierFlags: UInt32) {
        let new = HotkeyConfig(keyCode: keyCode, modifierFlags: modifierFlags)
        if new.modifierFlags == 0 {
            recordingShortcut = nil
            hotkeyConflictMessage = "Hold at least one modifier: ⌘, ⇧, ⌥, or ⌃."
            showHotkeyConflict = true
            return
        }
        if new == settings.clearConversationHotkey {
            recordingShortcut = nil
            hotkeyConflictMessage = "That combination is already used for Clear conversation."
            showHotkeyConflict = true
            return
        }
        settings.showPanelHotkey = new
        recordingShortcut = nil
    }

    private func recordClearChatHotkey(keyCode: UInt32, modifierFlags: UInt32) {
        let new = HotkeyConfig(keyCode: keyCode, modifierFlags: modifierFlags)
        if new.modifierFlags == 0 {
            recordingShortcut = nil
            hotkeyConflictMessage = "Hold at least one modifier: ⌘, ⇧, ⌥, or ⌃."
            showHotkeyConflict = true
            return
        }
        if new == settings.showPanelHotkey {
            recordingShortcut = nil
            hotkeyConflictMessage = "That combination is already used for Show or hide assistant."
            showHotkeyConflict = true
            return
        }
        if !new.canUseAsChatLocalShortcut {
            recordingShortcut = nil
            hotkeyConflictMessage = "Use a letter or number key (same positions as a US QWERTY keyboard) so the shortcut works in chat."
            showHotkeyConflict = true
            return
        }
        settings.clearConversationHotkey = new
        recordingShortcut = nil
    }

    // MARK: - Provider picker

    private var providerPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Model Provider")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)

            Picker("", selection: $settings.selectedProvider) {
                ForEach(ModelProviderKind.allCases) { kind in
                    HStack(spacing: 4) {
                        Text(kind.displayName)
                        if kind.hasFreeTier {
                            Text("(Free tier)")
                                .foregroundStyle(.green)
                                .font(.system(size: 10))
                        }
                    }
                    .tag(kind)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
        }
    }

    // MARK: - Per-provider configuration

    @ViewBuilder
    private var providerConfigSection: some View {
        switch settings.selectedProvider {
        case .foundationModels:
            foundationModelsConfig
        case .openAI:
            apiKeySection(key: $settings.openAIAPIKey, placeholder: "sk-...")
            modelPicker(selection: $settings.openAIModel, options: [
                ("gpt-4o", "GPT-4o"),
                ("gpt-4o-mini", "GPT-4o Mini"),
                ("gpt-4.1", "GPT-4.1"),
                ("gpt-4.1-mini", "GPT-4.1 Mini"),
                ("gpt-4.1-nano", "GPT-4.1 Nano"),
            ])
        case .claude:
            apiKeySection(key: $settings.claudeAPIKey, placeholder: "sk-ant-...")
            modelPicker(selection: $settings.claudeModel, options: [
                ("claude-sonnet-4-20250514", "Claude Sonnet 4"),
                ("claude-3-7-sonnet-20250219", "Claude 3.7 Sonnet"),
                ("claude-3-5-haiku-20241022", "Claude 3.5 Haiku"),
            ])
        case .gemini:
            apiKeySection(key: $settings.geminiAPIKey, placeholder: "AIza...")
            modelPicker(selection: $settings.geminiModel, options: [
                ("gemini-2.0-flash", "Gemini 2.0 Flash (recommended)"),
                ("gemini-2.5-flash", "Gemini 2.5 Flash (uses thinking tokens)"),
                ("gemini-2.5-pro", "Gemini 2.5 Pro (uses thinking tokens)"),
            ])
            freeTierNote("2.0 Flash recommended for free tier — 2.5 models consume extra thinking tokens")
        case .groq:
            apiKeySection(key: $settings.groqAPIKey, placeholder: "gsk_...")
            modelPicker(selection: $settings.groqModel, options: [
                ("llama-3.1-8b-instant", "Llama 3.1 8B (recommended)"),
                ("llama-3.3-70b-versatile", "Llama 3.3 70B (low free-tier limits)"),
                ("mixtral-8x7b-32768", "Mixtral 8x7B"),
            ])
            freeTierNote("8B model recommended — 70B has ~6K tokens/min on free tier")
        case .ollama:
            ollamaConfig
        case .openAICompatible:
            customEndpointConfig
        }
    }

    // MARK: - Apple Intelligence

    @ViewBuilder
    private var foundationModelsConfig: some View {
        let model = SystemLanguageModel.default
        HStack(spacing: 6) {
            switch model.availability {
            case .available:
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text("Apple Intelligence is available")
            case .unavailable(.appleIntelligenceNotEnabled):
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text("Enable Apple Intelligence in System Settings")
            case .unavailable(.modelNotReady):
                ProgressView().controlSize(.mini)
                Text("Model is downloading...")
            default:
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.red)
                Text("Not available on this device")
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(.vertical, 4)
    }

    // MARK: - API Key field + Verify button

    private func apiKeySection(key: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text("API Key")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    SecureField(placeholder, text: key)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                        .onChange(of: key.wrappedValue) { _, _ in
                            validationStatus = .unchecked
                        }

                    Button(action: verify) {
                        switch validationStatus {
                        case .checking:
                            ProgressView()
                                .controlSize(.mini)
                                .frame(width: 50)
                        default:
                            Text("Verify")
                                .frame(width: 50)
                        }
                    }
                    .disabled(validationStatus == .checking || key.wrappedValue.isEmpty)

                    validationIndicator
                }
            }
        }
    }

    @ViewBuilder
    private var validationIndicator: some View {
        switch validationStatus {
        case .unchecked:
            EmptyView()
        case .checking:
            EmptyView()
        case .valid:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.system(size: 14))
                .help("API key is valid")
        case .invalid(let msg):
            Image(systemName: "xmark.circle.fill")
                .foregroundStyle(.red)
                .font(.system(size: 14))
                .help(msg)
        }
    }

    // MARK: - Model picker

    /// Shows a Picker populated from the provider's live model list when available,
    /// otherwise falls back to the supplied static options.
    private func modelPicker(selection: Binding<String>, options: [(String, String)]) -> some View {
        let provider = settings.selectedProvider
        let dynamic = settings.availableModels[provider] ?? []
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Model")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Refresh") {
                    settings.refreshModels(for: provider)
                }
                .font(.system(size: 11))
                .buttonStyle(.borderless)
                .foregroundStyle(.blue)
            }
            if dynamic.isEmpty {
                // Fallback: static hardcoded options.
                Picker("", selection: selection) {
                    ForEach(options, id: \.0) { value, label in
                        Text(label).tag(value)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            } else {
                // Live model list from the provider API.
                Picker("", selection: selection) {
                    ForEach(dynamic, id: \.self) { model in
                        Text(model).tag(model)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }
        }
    }

    // MARK: - Free tier note

    private func freeTierNote(_ text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "gift.fill")
                .foregroundStyle(.green)
                .font(.system(size: 10))
            Text(text)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
        .padding(.top, 2)
    }

    // MARK: - Ollama

    /// The sandboxed app may be unable to locate the binary even when Ollama is installed and
    /// serving, so a reachable server also counts as "detected".
    private var ollamaDetected: Bool {
        ollamaManager.isInstalled || ollamaManager.status == .running || !ollamaManager.availableModels.isEmpty
    }

    private var ollamaConfig: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Server status + control
            HStack(spacing: 8) {
                ollamaStatusDot
                Text(ollamaManager.status.label)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                if ollamaManager.isManagedRunning || ollamaManager.status == .starting {
                    Button("Stop") { ollamaManager.stop() }
                        .font(.system(size: 11))
                        .disabled(ollamaManager.status == .starting)
                } else {
                    Button("Start Server") {
                        ollamaManager.start()
                    }
                    .font(.system(size: 11))
                    .disabled(!ollamaDetected)
                }
            }

            if !ollamaDetected {
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.system(size: 10))
                    Text("Ollama not found. Install from [ollama.com](https://ollama.com)")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }

            Toggle("Auto-start server when app launches", isOn: $settings.ollamaAutoStart)
                .font(.system(size: 11))
                .toggleStyle(.checkbox)

            Toggle("Let reasoning models think before answering (much slower)", isOn: $settings.ollamaThinking)
                .font(.system(size: 11))
                .toggleStyle(.checkbox)
                .help("For models like Qwen 3 or DeepSeek-R1. Off skips the hidden reasoning step, which is usually 5–10× faster.")

            Divider()

            // Server URL
            VStack(alignment: .leading, spacing: 4) {
                Text("Server URL")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("http://127.0.0.1:11434", text: $settings.ollamaBaseURL)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
            }

            // Model selection
            VStack(alignment: .leading, spacing: 4) {
                Text("Model")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    TextField("llama3.2", text: $settings.ollamaModel)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                    
                    Menu("Select...") {
                        Section("Recommended") {
                            Button("llama3.3") { settings.ollamaModel = "llama3.3" }
                            Button("llama3.2") { settings.ollamaModel = "llama3.2" }
                            Button("qwen2.5-coder:32b") { settings.ollamaModel = "qwen2.5-coder:32b" }
                            Button("deepseek-r1:14b") { settings.ollamaModel = "deepseek-r1:14b" }
                            Button("phi4") { settings.ollamaModel = "phi4" }
                            Button("mixtral") { settings.ollamaModel = "mixtral" }
                        }
                        if !ollamaManager.availableModels.isEmpty {
                            Section("Installed") {
                                ForEach(ollamaManager.availableModels, id: \.self) { model in
                                    Button(model) { settings.ollamaModel = model }
                                }
                            }
                        }
                    }
                    .font(.system(size: 11))
                    .fixedSize()
                    
                    Button("Pull") {
                        Task { await ollamaManager.pullModel(settings.ollamaModel) }
                    }
                    .font(.system(size: 11))
                    .disabled(
                        settings.ollamaModel.isEmpty ||
                        ollamaManager.status == .stopped ||
                        ollamaManager.status == .starting ||
                        isPulling
                    )
                }
            }

            // Pull progress
            if isPulling {
                VStack(alignment: .leading, spacing: 2) {
                    ProgressView(value: ollamaManager.pullProgress)
                        .progressViewStyle(.linear)
                    Text("\(Int(ollamaManager.pullProgress * 100))%")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .onAppear {
            Task { await ollamaManager.checkExternalServer() }
        }
    }

    private var isPulling: Bool {
        if case .pulling = ollamaManager.status { return true }
        return false
    }

    @ViewBuilder
    private var ollamaStatusDot: some View {
        switch ollamaManager.status {
        case .running:
            Circle().fill(.green).frame(width: 8, height: 8)
        case .starting, .pulling:
            ProgressView().controlSize(.mini)
        case .stopped:
            Circle().fill(.gray).frame(width: 8, height: 8)
        case .error:
            Circle().fill(.red).frame(width: 8, height: 8)
        }
    }

    // MARK: - Custom OpenAI-Compatible

    private var customEndpointConfig: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Base URL")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("https://api.example.com/v1", text: $settings.customBaseURL)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
            }

            apiKeySection(key: $settings.customAPIKey, placeholder: "API key")

            VStack(alignment: .leading, spacing: 4) {
                Text("Model Name")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("model-name", text: $settings.customModel)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
            }

            HStack(spacing: 4) {
                Image(systemName: "info.circle")
                    .foregroundStyle(.secondary)
                    .font(.system(size: 10))
                Text("Works with DeepSeek, OpenRouter, Together AI, and any OpenAI-compatible API.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 2)
        }
    }

    // MARK: - Verify action

    private func verify() {
        validationStatus = .checking
        Task {
            let result = await APIKeyValidator.validate(
                provider: settings.selectedProvider,
                settings: settings
            )
            await MainActor.run {
                validationStatus = result
                // Trigger model list refresh after a successful validation.
                if case .valid = result {
                    settings.refreshModels(for: settings.selectedProvider)
                }
            }
        }
    }

    // MARK: - Link Rules

    private var linkRulesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                Text("Link Rules")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    editorDraft = LinkRule(name: "", pattern: "", urlTemplate: "")
                    editorOriginalID = nil
                    editorPresented = true
                } label: {
                    Label("Add Rule", systemImage: "plus")
                        .font(.system(size: 11))
                }
            }

            Text("Turn regex pattern matches in task descriptions into clickable links.")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)

            if settings.linkRules.isEmpty {
                Text("No link rules configured yet.")
                    .font(.system(size: 11))
                    .foregroundStyle(.quaternary)
                    .padding(.vertical, 2)
            } else {
                VStack(spacing: 4) {
                    ForEach(settings.linkRules) { rule in
                        linkRuleRow(for: rule)
                    }
                }
            }
        }
    }

    private func linkRuleRow(for rule: LinkRule) -> some View {
        HStack(spacing: 8) {
            Toggle(
                isOn: Binding(
                    get: { rule.isEnabled },
                    set: { newVal in
                        var rules = settings.linkRules
                        if let idx = rules.firstIndex(where: { $0.id == rule.id }) {
                            rules[idx].isEnabled = newVal
                            settings.linkRules = rules
                        }
                    }
                )
            ) { EmptyView() }
            .toggleStyle(.checkbox)
            .help(rule.isEnabled ? "Disable rule" : "Enable rule")

            VStack(alignment: .leading, spacing: 1) {
                Text(rule.name.isEmpty ? "Untitled" : rule.name)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                Text(rule.pattern)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            Spacer()

            Button {
                editorDraft = rule
                editorOriginalID = rule.id
                editorPresented = true
            } label: {
                Image(systemName: "pencil")
                    .font(.system(size: 10))
            }
            .buttonStyle(.plain)
            .help("Edit rule")

            Button {
                withAnimation {
                    settings.linkRules.removeAll { $0.id == rule.id }
                }
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 10))
                    .foregroundStyle(.red.opacity(0.7))
            }
            .buttonStyle(.plain)
            .help("Delete rule")
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(.quaternary.opacity(0.3))
        )
    }
}
