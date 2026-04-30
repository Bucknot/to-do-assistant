# Todo Assistant

A native macOS menu bar app for managing your tasks with natural language. Powered by Apple's Foundation Models framework (on-device AI), with fallback support for OpenAI, Claude, Gemini, Groq, and Ollama.

## Features

- **On-device AI** via Apple Foundation Models — private, fast, no API key needed
- **ChatGPT** support for cloud-powered intelligence (requires OpenAI API key)
- **Claude, Gemini, Groq** for additional cloud model choices
- **Ollama** support for self-hosted local models
- **Global hotkey** (Cmd+Shift+X) to summon the floating assistant panel
- **Tool calling** — the AI creates, updates, and completes tasks automatically
- **Native SwiftUI** — lightweight menu bar app, no Dock icon
- **Automatic updates** via Sparkle (Xcode builds only)

## Requirements

| Backend | Requirements |
|---|---|
| **On-Device (Apple Intelligence)** | macOS 26.0+, Apple Silicon, Apple Intelligence enabled |
| **ChatGPT / OpenAI** | macOS 26.0+, OpenAI API key |
| **Claude** | macOS 26.0+, Anthropic API key |
| **Gemini** | macOS 26.0+, Google AI API key |
| **Groq** | macOS 26.0+, Groq API key |
| **Ollama** | macOS 26.0+, Ollama installed (`brew install ollama`) |

## Build & Run

```bash
# Build the app bundle
./build.sh

# Run
open "build/Todo Assistant.app"
```

Or open `TodoAssistant/project.yml` with XcodeGen to generate an Xcode project (required for Sparkle auto-updates):

```bash
cd TodoAssistant
xcodegen generate
open TodoAssistant.xcodeproj
```

## Usage

1. Launch the app — it appears as a checkmark icon in the menu bar
2. Press **Cmd+Shift+X** to open the assistant panel
3. Type natural language commands:
   - "Add a task to fix the login bug with subtasks: investigate, write fix, write tests"
   - "Mark the investigate subtask as done"
   - "What are my current tasks?"
4. Select your preferred model backend from the menu bar dropdown or Settings

## Architecture

```
TodoAssistant/
├── Models/
│   ├── TodoStore.swift          # Actor-based JSON todo storage
│   ├── TodoModels.swift         # Data types + @Generable response types
│   ├── LinkRule.swift           # URL link rules
│   └── LinkRuleEngine.swift     # Link rule matching logic
├── Tools/
│   ├── AddTaskTool.swift        # Foundation Models Tool conformance
│   ├── AddSubtaskTool.swift
│   ├── AddSubSubtaskTool.swift
│   ├── CompleteSubtaskTool.swift
│   ├── CompleteTaskTool.swift
│   ├── UpdateTool.swift
│   └── SetStatusTool.swift
├── Providers/
│   ├── ModelProvider.swift      # Protocol + ProviderSettings (@MainActor)
│   ├── SystemPrompt.swift       # Shared LLM system prompt
│   ├── ToolSchemas.swift        # OpenAI-compatible tool JSON schemas
│   ├── ToolExecutor.swift       # Shared tool dispatch for cloud providers
│   ├── ModelListFetcher.swift   # Fetches available models from provider APIs
│   ├── APIKeyValidator.swift    # Validates API keys against provider endpoints
│   ├── FoundationModelProvider.swift  # On-device Apple Intelligence
│   ├── ChatGPTProvider.swift    # OpenAI API
│   ├── ClaudeProvider.swift     # Anthropic Claude API
│   ├── GeminiProvider.swift     # Google Gemini API
│   ├── GroqProvider.swift       # Groq API
│   ├── OllamaProvider.swift     # Ollama HTTP API
│   └── OllamaManager.swift      # Ollama process lifecycle
├── Services/
│   ├── KeychainStore.swift      # API key storage in the macOS Keychain
│   ├── APIServer.swift          # Local HTTP server for external integrations
│   ├── AssistantNotifications.swift  # UNUserNotification integration
│   ├── CrashReporter.swift      # MetricKit crash report collection
│   └── SparkleHost.swift        # Sparkle updater wrapper (Xcode builds)
├── Views/
│   ├── ResponseView.swift       # Native SwiftUI response rendering
│   ├── SettingsView.swift       # Model selection + configuration
│   ├── TaskBoardView.swift      # Kanban-style task board
│   ├── HotkeyRecorderViews.swift
│   └── LinkRuleEditorView.swift
├── PanelContentView.swift       # Main panel UI + ViewModel
├── PanelController.swift        # Floating panel lifecycle
├── SettingsWindowController.swift
├── TodoAssistantApp.swift       # App entry point + menu bar
├── FloatingPanel.swift          # NSPanel overlay
├── HotkeyManager.swift          # Global hotkey (Carbon API)
└── FileLogger.swift             # File-based logging with level filtering
```

## Data Storage

Todos are stored in `~/Library/Application Support/TodoAssistant/todos.json`.

Logs are written to `~/Library/Application Support/TodoAssistant/logs/` (7-day rotation, 50 MB cap).

Crash reports collected via MetricKit are written to `~/Library/Application Support/TodoAssistant/crash-reports/`.

## Distribution

The app is signed with a **Developer ID Application** certificate for distribution outside the Mac App Store. To build a signed, notarized bundle:

```bash
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
NOTARYTOOL_APPLE_ID="you@example.com" \
NOTARYTOOL_PASSWORD="@keychain:AC_PASSWORD" \
NOTARYTOOL_TEAM_ID="TEAMID" \
./build.sh
```

**Automatic updates** are provided via [Sparkle 2](https://sparkle-project.org). The update feed URL is set in `Info.plist` (`SUFeedURL`) and defaults to a placeholder — update this to your actual appcast URL before shipping. To generate a signed release:

1. Build and notarize the app (see above).
2. Run `generate_appcast` (bundled with Sparkle) on the release artifact.
3. Upload the artifact and `appcast.xml` to your hosting.

## License

MIT
