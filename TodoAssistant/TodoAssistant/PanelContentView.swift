import SwiftUI
import AppKit

// MARK: - Chat message model

struct ChatMessage: Identifiable, Equatable {
    let id = UUID()
    let role: Role
    let text: String

    enum Role: Equatable {
        case user
        case assistant
        case tool
    }
}

// MARK: - Focus routing
//
// Every programmatic focus change in the panel goes through `PanelViewModel.requestFocus`.
// Before this, each pane kept its own trigger flag and its own delayed `asyncAfter`. Those
// raced each other: for example, the "focus chat on show" timer would fire after ⌘N and
// pull focus back out of the new-task field. Requests carry a serial number, so the same
// target can be requested twice in a row and still be seen as a change. Callers can also
// tell when a newer request has superseded theirs.

enum PanelFocusTarget: Equatable {
    case chatInput
    case taskSearch
    case taskBoard
    case newTask
}

struct PanelFocusRequest: Equatable {
    let target: PanelFocusTarget
    let serial: Int
}

// MARK: - View model

@MainActor
final class PanelViewModel: ObservableObject {
    @Published var inputText = ""
    @Published var messages: [ChatMessage] = []
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published private(set) var focusRequest: PanelFocusRequest?
    private(set) var focusSerial = 0

    let storeVM: TodoStoreViewModel

    private var promptHistory: [String] = []
    private var historyIndex = -1
    private var currentProvider: (any ModelProvider)?
    private var currentProviderKind: ModelProviderKind?
    /// Ollama's thinking setting the current provider was built with; changing it rebuilds.
    private var currentOllamaThinking: Bool?
    nonisolated(unsafe) private var toolExecObserver: (any NSObjectProtocol)?
    private var currentTask: Task<Void, Never>?

    /// Set by `PanelController` so we can skip banners when the panel is open.
    var isAssistantPanelVisible: (() -> Bool)?

    private static let toolTraceSkipNames: Set<String> = [
        "getStatus", "listTasks", "getTasks", "get_status", "list_tasks",
        "searchTasks", "search_tasks",
    ]

    func requestFocus(_ target: PanelFocusTarget) {
        focusSerial += 1
        focusRequest = PanelFocusRequest(target: target, serial: focusSerial)
    }

    init(storeVM: TodoStoreViewModel) {
        self.storeVM = storeVM
        toolExecObserver = NotificationCenter.default.addObserver(
            forName: ToolCallTelemetry.notification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let name = (note.userInfo?["name"] as? String) ?? "tool"
            let rawDetail = (note.userInfo?["detail"] as? String) ?? ""
            MainActor.assumeIsolated {
                guard let self else { return }
                guard self.isLoading else { return }
                guard !Self.toolTraceSkipNames.contains(name) else { return }
                let detail = rawDetail.count > 150
                    ? String(rawDetail.prefix(150)) + "…"
                    : rawDetail
                let summary = detail.isEmpty ? name : "\(name): \(detail)"
                self.messages.append(ChatMessage(role: .tool, text: summary))
            }
        }
    }

    deinit {
        if let toolExecObserver {
            NotificationCenter.default.removeObserver(toolExecObserver)
        }
    }

    func send() {
        let prompt = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, !isLoading else { return }

        promptHistory.append(prompt)
        historyIndex = promptHistory.count
        inputText = ""
        errorMessage = nil
        isLoading = true

        messages.append(ChatMessage(role: .user, text: prompt))

        // Run LLM + HTTP off the main actor so the panel stays responsive during long local inference.
        currentTask = Task.detached(priority: .userInitiated) { [weak self] in
            let flog = FileLogger.shared
            do {
                let (todoContext, provider) = try await Task { @MainActor [weak self] in
                    guard let self else { throw CancellationError() }
                    // Build a small, relevance-filtered context for THIS message instead of
                    // dumping the whole tree. storeVM.tasks is the in-memory source of truth.
                    let ctx = PromptContext.contextForPrompt(userPrompt: prompt, tasks: self.storeVM.tasks)
                    let p = self.getOrCreateProvider()
                    return (ctx, p)
                }.value
                flog.info("Prompt: \(prompt.prefix(100)) | Provider: \(provider.kind.displayName)", category: "Assistant")
                let result = try await provider.respond(to: prompt, todoContext: todoContext)
                flog.info("Response (\(result.count) chars)", category: "Assistant")
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.messages.append(ChatMessage(role: .assistant, text: result))
                    self.isLoading = false
                    AssistantNotifications.deliverIfPanelHidden(
                        fullText: result,
                        isError: false,
                        isPanelVisible: { self.isAssistantPanelVisible?() ?? false }
                    )
                }
            } catch is CancellationError {
                await MainActor.run { [weak self] in
                    self?.isLoading = false
                }
            } catch {
                flog.error("Provider error: \(error)", category: "Assistant")
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.errorMessage = error.localizedDescription
                    self.isLoading = false
                    AssistantNotifications.deliverIfPanelHidden(
                        fullText: error.localizedDescription,
                        isError: true,
                        isPanelVisible: { self.isAssistantPanelVisible?() ?? false }
                    )
                }
            }
        }
    }

    func navigateHistory(direction: Int) {
        guard !promptHistory.isEmpty else { return }
        let newIndex = historyIndex + direction
        if newIndex >= 0 && newIndex < promptHistory.count {
            historyIndex = newIndex
            inputText = promptHistory[newIndex]
        } else if newIndex >= promptHistory.count {
            historyIndex = promptHistory.count
            inputText = ""
        }
    }

    func clearConversation() {
        currentTask?.cancel()
        currentTask = nil
        messages.removeAll()
        errorMessage = nil
        isLoading = false
        Task {
            await currentProvider?.resetSession()
            currentProvider = nil
            currentProviderKind = nil
            currentOllamaThinking = nil
        }
    }

    private func getOrCreateProvider() -> any ModelProvider {
        let settings = ProviderSettings.shared
        let wantedKind = settings.selectedProvider

        let wantedThinking: Bool? = wantedKind == .ollama ? settings.ollamaThinking : nil
        if let existing = currentProvider, currentProviderKind == wantedKind,
           currentOllamaThinking == wantedThinking {
            return existing
        }

        let provider: any ModelProvider
        switch wantedKind {
        case .foundationModels:
            provider = FoundationModelProvider(storeVM: storeVM)
        case .openAI:
            provider = ChatGPTProvider(storeVM: storeVM, apiKey: settings.openAIAPIKey,
                                       model: settings.openAIModel, kind: .openAI)
        case .claude:
            provider = ClaudeProvider(storeVM: storeVM, apiKey: settings.claudeAPIKey,
                                      model: settings.claudeModel)
        case .gemini:
            provider = GeminiProvider(storeVM: storeVM, apiKey: settings.geminiAPIKey,
                                      model: settings.geminiModel)
        case .groq:
            provider = ChatGPTProvider(storeVM: storeVM, apiKey: settings.groqAPIKey,
                                       model: settings.groqModel,
                                       baseURL: "https://api.groq.com/openai/v1", kind: .groq)
        case .ollama:
            provider = OllamaProvider(storeVM: storeVM, baseURL: settings.ollamaBaseURL,
                                      model: settings.ollamaModel,
                                      thinking: settings.ollamaThinking)
        case .openAICompatible:
            provider = ChatGPTProvider(storeVM: storeVM, apiKey: settings.customAPIKey,
                                       model: settings.customModel,
                                       baseURL: settings.customBaseURL, kind: .openAICompatible)
        }

        currentProvider = provider
        currentProviderKind = wantedKind
        currentOllamaThinking = wantedThinking
        FileLogger.shared.info("Created new provider: \(wantedKind.displayName)", category: "Assistant")
        return provider
    }
}

// MARK: - Main split-pane view

struct PanelContentView: View {
    @ObservedObject var viewModel: PanelViewModel
    @ObservedObject private var shortcutSettings = ProviderSettings.shared
    @ObservedObject private var ollamaManager = OllamaManager.shared
    @FocusState private var isInputFocused: Bool

    private static let commandLikeModifiers: SwiftUI.EventModifiers = [.command, .shift, .option, .control]

    var body: some View {
        HStack(spacing: 0) {
            chatPane
                .frame(width: 380)

            Rectangle()
                .fill(.quaternary.opacity(0.5))
                .frame(width: 1)

            TaskBoardView(
                storeVM: viewModel.storeVM,
                focusRequest: viewModel.focusRequest,
                requestFocus: { [weak viewModel] in viewModel?.requestFocus($0) },
                currentFocusSerial: { [weak viewModel] in viewModel?.focusSerial ?? 0 }
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Shape the material itself instead of clipShape-ing the whole 1100pt panel.
        // A root-level clip makes every animation in either pane go through an
        // offscreen mask pass for the full window.
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onAppear {
            // Initial chat focus is requested by PanelController.showPanel.
            if shortcutSettings.selectedProvider == .ollama {
                Task { await ollamaManager.checkExternalServer() }
            }
        }
        .onChange(of: shortcutSettings.selectedProvider) { _, newValue in
            if newValue == .ollama {
                Task { await ollamaManager.checkExternalServer() }
            }
        }
        .onChange(of: viewModel.focusRequest) { _, request in
            if request?.target == .chatInput {
                isInputFocused = true
            }
        }
        .onChange(of: viewModel.isLoading) { _, newValue in
            guard !newValue else { return }
            // Return to the chat box when a reply lands, but only if the user isn't
            // typing somewhere else (task title, search, subtask) in the meantime.
            let serial = viewModel.focusSerial
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                guard viewModel.focusSerial == serial,
                      !(NSApp.keyWindow?.firstResponder is NSTextView) else { return }
                viewModel.requestFocus(.chatInput)
            }
        }
    }

    private func normalizedCommandLike(_ m: SwiftUI.EventModifiers) -> SwiftUI.EventModifiers {
        m.intersection(Self.commandLikeModifiers)
    }

    // MARK: - Left pane (chat)

    private var chatPane: some View {
        VStack(spacing: 0) {
            headerBar

            Divider().opacity(0.3)

            if shortcutSettings.selectedProvider == .ollama {
                ollamaBootBanner
            }

            ChatHistoryView(messages: viewModel.messages, isLoading: viewModel.isLoading)

            if viewModel.errorMessage != nil {
                errorSection
            }

            inputSection
        }
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "bubble.left.and.text.bubble.right.fill")
                .foregroundStyle(.secondary)
                .font(.system(size: 14))
            Text("Chat")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.primary)
            Spacer()
            Text(shortcutSettings.selectedProvider.displayName)
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
            clearHeaderButton
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var ollamaBootBanner: some View {
        switch ollamaManager.status {
        case .starting:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Ollama is starting — waiting for the local server…")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.12))
        case .pulling(let modelName):
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Pulling Ollama model “\(modelName)”…")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ProgressView(value: ollamaManager.pullProgress)
                    .progressViewStyle(.linear)
                    .tint(.orange)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.12))
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private var clearHeaderButton: some View {
        let cfg = shortcutSettings.clearConversationHotkey
        let label = cfg.displayString
        if let ch = cfg.swiftUIKeyCharacter {
            Button {
                viewModel.clearConversation()
            } label: {
                HStack(spacing: 5) {
                    Text("Clear")
                    Text(label)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(.quaternary.opacity(0.65))
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .keyboardShortcut(KeyEquivalent(ch), modifiers: cfg.swiftUIEventModifiers)
            .accessibilityLabel("Clear conversation, shortcut \(label)")
            .help("Clear chat and reset the model session (\(label))")
        } else {
            Button {
                viewModel.clearConversation()
            } label: {
                HStack(spacing: 5) {
                    Text("Clear")
                    Text(label)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(.quaternary.opacity(0.65))
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel("Clear conversation")
            .help("Clear chat (set a letter or number key in Settings for a keyboard shortcut)")
        }
    }

    private var inputSection: some View {
        HStack(spacing: 8) {
            chatInputField

            if viewModel.isLoading {
                ProgressView()
                    .controlSize(.small)
            } else {
                Button(action: { viewModel.send() }) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(viewModel.inputText.isEmpty ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.tint))
                }
                .buttonStyle(.plain)
                .disabled(viewModel.inputText.isEmpty)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.quaternary.opacity(0.5))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
    }

    @ViewBuilder
    private var chatInputField: some View {
        let cfg = shortcutSettings.clearConversationHotkey
        let base = TextField("Ask the assistant...", text: $viewModel.inputText, axis: .vertical)
            .textFieldStyle(.plain)
            .font(.system(size: 14))
            .lineLimit(1...6)
            .focused($isInputFocused)
            .onSubmit {
                viewModel.send()
            }
            .onKeyPress(.escape) {
                guard isInputFocused else { return .ignored }
                isInputFocused = false
                return .handled
            }
            .onKeyPress(.tab) {
                isInputFocused = false
                viewModel.requestFocus(.taskBoard)
                return .handled
            }
            .onKeyPress(.upArrow) {
                if viewModel.inputText.isEmpty {
                    viewModel.navigateHistory(direction: -1)
                    return .handled
                }
                return .ignored
            }
            .onKeyPress(.downArrow) {
                viewModel.navigateHistory(direction: 1)
                return .handled
            }

        if let ch = cfg.swiftUIKeyCharacter, cfg.canUseAsChatLocalShortcut {
            base
                .onKeyPress(keys: [.init(ch)], phases: .down) { press in
                    guard normalizedCommandLike(press.modifiers) == normalizedCommandLike(cfg.swiftUIEventModifiers) else {
                        return .ignored
                    }
                    viewModel.clearConversation()
                    return .handled
                }
        } else {
            base
        }
    }

    private var errorSection: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(.red)
                .font(.system(size: 12))
            Text(viewModel.errorMessage ?? "Unknown error")
                .font(.system(size: 12))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.red.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}
