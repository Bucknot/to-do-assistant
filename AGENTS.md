# Todo Assistant — Agent Guide

This is a macOS menu-bar app (Swift 6, macOS 26) that lets you manage a todo list using natural language. The user types a prompt; the app forwards it to an LLM which calls tools to read/write the todo store.

For the full architecture overview and folder structure, see [README.md](README.md).

---

## Phase assumptions

The following phases are assumed complete before making further changes:

- **Phase 1** — Services/ dir, KeychainStore, API keys in Keychain, sandbox + hardened runtime, API server bearer auth, Developer ID signing support
- **Phase 2** — .gitignore, providers→actors, ToolExecutor: Sendable, force unwraps replaced, FileLogger DateFormatter cached, 7-day log rotation
- **Phase 3** — VERSION file, TodoAssistantUnitTests (23 tests), VERSION injected in build.sh, CI workflow
- **Phase 4** — LinkRuleEngine→Models/, Services/ (APIServer + AssistantNotifications), SystemPrompt.swift, ToolSchemas.swift, PanelController.swift, SettingsWindowController.swift split out; ToolExecutor halved
- **Phase 5** — Observability (FileLogger log levels + size cap, CrashReporter MetricKit), Sparkle auto-update, model list fetching, README/AGENTS cleanup

---

## Key files for logic changes

- `Providers/ToolExecutor.swift` — shared tool dispatch for all non-Apple providers
- `Providers/SystemPrompt.swift` — LLM system prompt (affects all non-Apple providers)
- `Providers/FoundationModelProvider.swift` — Apple Intelligence instructions block
- `Providers/ModelListFetcher.swift` — fetches available models from provider APIs
- `Tools/*.swift` — tool descriptions (shown to the LLM)
- `Services/CrashReporter.swift` — MetricKit crash report collection
- `Services/SparkleHost.swift` — Sparkle updater wrapper (Xcode builds only)
- `TodoAssistantTests/Tests/AllTests.swift` — all test cases

---

## Test Verification — Required Before Shipping

Any change to the following **must** be verified by running the test suite:

- System prompt (in `ToolExecutor.systemPrompt` or `FoundationModelProvider.instructions`)
- Tool descriptions or parameter schemas (`Tools/*.swift`, `ToolExecutor.openAIToolDefinitions`)
- Tool execution logic (`ToolExecutor.execute`, tool `call()` methods)
- `TodoStore` / `TodoStoreViewModel` operations
- Provider request/response parsing (`OllamaProvider`, `ChatGPTProvider`, etc.)

### How to run

```bash
# Ollama (default, requires Ollama running with llama3.2)
./run-tests.sh

# More runs for statistical confidence
./run-tests.sh --runs 5

# Different model
./run-tests.sh --model llama3.1:8b --runs 3

# Apple Intelligence
./run-tests.sh --provider apple --runs 3

# Both providers
./run-tests.sh --provider all --runs 3
```

Reports are saved to `~/Library/Application Support/TodoAssistant/test-reports/`.

### Pass/fail interpretation

| Category | Minimum acceptable pass rate |
|---|---|
| Update Status | ≥ 60% |
| Create with Subtasks | ≥ 40% |
| Edit Task / Subtask | ≥ 40% |
| Multi-Item Edit | ≥ 40% |
| Sub-Sub-Tasks | ≥ 40% |

If a change causes a category to drop **more than 15 percentage points** from the baseline reported in the last commit, treat it as a regression and do not ship until fixed.

### Baseline (llama3.2, 3 runs/test)

Run `./run-tests.sh --runs 3` and commit the report alongside the change so the next agent has a baseline to compare against.

---

## Coding conventions

- Swift 6 strict concurrency — all `@MainActor` code only touches UI/ViewModel, pure logic lives in actors or value types.
- `TodoStore` is an `actor`; always `await` its methods.
- Do not add new LLM providers without also adding them to `ProviderSettings` and `ModelProvider.kind`.
- Test cases live in `TodoAssistantTests/Tests/AllTests.swift`. Add new test cases in the matching category section. Each test must have a unique `id` string.
- Sparkle and MetricKit usage must be guarded with `#if canImport(...)` so the swiftc `build.sh` path remains functional without SPM resolution.

---

## Building

```bash
# Main app (swiftc, no Sparkle)
./build.sh

# Test runner (build only)
./run-tests.sh --build-only

# Full app with Sparkle (requires Xcode / xcodegen)
cd TodoAssistant && xcodegen generate && xcodebuild ...
```

