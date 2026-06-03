# Context Token Optimization Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Stop injecting the entire todo tree into every chat turn — send only active tasks (relevance-expanded), cache the static rules for Claude, and refresh on-device context every turn, without dropping accuracy.

**Architecture:** A new pure `PromptContext.contextForPrompt(userPrompt:tasks:)` builds a small per-turn context: every active task as a one-line title, with full subtask/sub-subtask detail only for tasks whose text overlaps the user message (top-K), and completed tasks collapsed to a count. `PanelContentView` builds this filtered string once per turn (it already has both the prompt and the task list) and passes it as `todoContext` to every provider — so providers need almost no change. The old arbitrary char-truncation and the greeting special-case are removed because the default context is now small. Claude additionally splits its system prompt into a cached static-rules block plus a small dynamic task-list block, built once per turn instead of once per tool-loop iteration.

**Tech Stack:** Swift 6, macOS 26, XCTest (target `TodoAssistantUnitTests`), xcodegen, FoundationModels, Anthropic Messages API.

---

## File Structure

- `TodoAssistant/TodoAssistant/Providers/PromptContext.swift` — **modify.** Remove `isConversational`, `clampedSummary`, `maxTodoContextChars`, and the old `contextForPrompt(userPrompt:rawSummary:)`. Keep `buildSummary(from:)` (full, used by the `getStatus` tool). Add: `keywords(from:)`, `relevanceScore(task:keywords:)`, `renderTask(_:detail:)`, the new `contextForPrompt(userPrompt:tasks:)`, and `isEmptyContext(_:)`.
- `TodoAssistant/TodoAssistant/Providers/SystemPrompt.swift` — **modify.** Split into `staticRules` (cacheable, constant) + `dynamicContext(todoContext:)` (task list + empty-list note). `build(todoContext:)` composes the two (unchanged output for string-system providers).
- `TodoAssistant/TodoAssistant/PanelContentView.swift` — **modify.** Build the filtered context from `storeVM.tasks` + `prompt` instead of `promptSummary()`.
- `TodoAssistant/TodoAssistant/Providers/ClaudeProvider.swift` — **modify.** Build the system block array once per `respond()`; send it as a two-block array with `cache_control` on the static block.
- `TodoAssistant/TodoAssistant/Providers/FoundationModelProvider.swift` — **modify.** Embed `todoContext` every turn (drop the first-prompt-only gating and its own `contextForPrompt` call).
- `TodoAssistant/TodoAssistantUnitTests/PromptContextTests.swift` — **create.** Unit tests for the new pure context logic.

**Out of scope (deliberately unchanged):** the 8-character hex ID scheme and `ToolExecutor` resolvers (changing the ID format would ripple into every tool call); `buildSummary(from:)` output (kept full for the `getStatus` tool); `ChatGPTProvider`, `OllamaProvider`, `GeminiProvider` (they already call `SystemPrompt.build(todoContext:)` and receive the pre-filtered string, so they need no edit).

---

## Task 1: New pure context builder in PromptContext

**Files:**
- Modify: `TodoAssistant/TodoAssistant/Providers/PromptContext.swift`
- Test: `TodoAssistant/TodoAssistantUnitTests/PromptContextTests.swift` (create)

- [ ] **Step 1: Write the failing tests**

Create `TodoAssistant/TodoAssistantUnitTests/PromptContextTests.swift`:

```swift
import XCTest
import Foundation

final class PromptContextTests: XCTestCase {

    private func task(_ desc: String, _ status: TaskStatus = .open, subs: [Subtask] = []) -> TodoTask {
        TodoTask(id: UUID(), description: desc, status: status, subtasks: subs, createdAt: Date())
    }
    private func sub(_ desc: String, _ status: TaskStatus = .open, ss: [SubSubtask] = []) -> Subtask {
        Subtask(id: UUID(), description: desc, status: status, subsubtasks: ss, createdAt: Date())
    }
    private func subsub(_ desc: String, _ status: TaskStatus = .open) -> SubSubtask {
        SubSubtask(id: UUID(), description: desc, status: status, createdAt: Date())
    }

    // Empty / completed-only handling
    func testContext_emptyList_returnsNoTasksSentinel() {
        XCTAssertEqual(PromptContext.contextForPrompt(userPrompt: "hi", tasks: []), "No tasks.")
        XCTAssertTrue(PromptContext.isEmptyContext("No tasks."))
    }

    func testContext_onlyCompletedTasks_isTreatedAsEmptyButReportsCount() {
        let tasks = [task("ship release", .completed)]
        let ctx = PromptContext.contextForPrompt(userPrompt: "add a new thing", tasks: tasks)
        XCTAssertTrue(ctx.hasPrefix("No active tasks"))
        XCTAssertTrue(ctx.contains("1 completed"))
        XCTAssertTrue(PromptContext.isEmptyContext(ctx))
    }

    // Completed active-list elision
    func testContext_completedTasksAreHiddenWithCount() {
        let tasks = [task("write spec"), task("done thing", .completed), task("old thing", .completed)]
        let ctx = PromptContext.contextForPrompt(userPrompt: "unrelated words", tasks: tasks)
        XCTAssertTrue(ctx.contains("write spec"))
        XCTAssertFalse(ctx.contains("done thing"))
        XCTAssertTrue(ctx.contains("+2 completed"))
    }

    // Tiering: unmatched tasks are compact (no subtask text), matched are expanded
    func testContext_unmatchedTaskOmitsSubtaskDetail() {
        let t = task("plan offsite", subs: [sub("book venue"), sub("send invites")])
        let ctx = PromptContext.contextForPrompt(userPrompt: "say hello", tasks: [t])
        XCTAssertTrue(ctx.contains("plan offsite"))
        XCTAssertFalse(ctx.contains("book venue"))
        XCTAssertFalse(ctx.contains("send invites"))
        XCTAssertTrue(ctx.contains("(0/2)"), "compact line shows progress counts: \(ctx)")
    }

    func testContext_matchedTaskExpandsSubtasks() {
        let t = task("plan offsite", subs: [sub("book venue"), sub("send invites")])
        let ctx = PromptContext.contextForPrompt(userPrompt: "book the venue for the offsite", tasks: [t])
        XCTAssertTrue(ctx.contains("book venue"))
        XCTAssertTrue(ctx.contains("send invites"))
    }

    func testContext_matchedTaskExpandsActiveSubSubtasksButHidesCompletedChildren() {
        let s = sub("qa pass", subsubtasks: [subsub("test login"), subsub("test payments", .completed)])
        let t = task("ship release", subs: [s])
        let ctx = PromptContext.contextForPrompt(userPrompt: "qa pass for the release", tasks: [t])
        XCTAssertTrue(ctx.contains("test login"))
        XCTAssertFalse(ctx.contains("test payments"), "completed children are hidden even in expanded view")
        XCTAssertTrue(ctx.contains("(1/2)"), "subtask line still shows done/total: \(ctx)")
    }

    // Relevance cap: only the top-K matches expand
    func testContext_capsExpandedTasksToMax() {
        // 12 tasks all containing the keyword "report"
        let tasks = (0..<12).map { task("report number \($0)", subs: [sub("detail \($0)")]) }
        let ctx = PromptContext.contextForPrompt(userPrompt: "report", tasks: tasks)
        let expandedCount = (0..<12).filter { ctx.contains("detail \($0)") }.count
        XCTAssertLessThanOrEqual(expandedCount, 8, "no more than maxExpanded subtrees rendered")
        XCTAssertGreaterThan(expandedCount, 0)
    }

    // Keyword extraction drops stopwords and short tokens
    func testKeywords_dropsStopwordsAndShortTokens() {
        let kw = PromptContext.keywords(from: "I am on the qa")
        XCTAssertTrue(kw.contains("qa"))
        XCTAssertFalse(kw.contains("the"))
        XCTAssertFalse(kw.contains("on"))
        XCTAssertFalse(kw.contains("am"))
    }

    // 8-char IDs still present so the resolver/tools keep working
    func testContext_includesEightCharTaskID() {
        let t = task("buy milk")
        let ctx = PromptContext.contextForPrompt(userPrompt: "groceries", tasks: [t])
        let shortID = String(t.id.uuidString.prefix(8))
        XCTAssertTrue(ctx.contains("taskID=\(shortID)"), "context: \(ctx)")
    }
}
```

- [ ] **Step 2: Run the tests to verify they fail to compile/fail**

Run:
```bash
cd TodoAssistant && xcodegen generate
xcodebuild test -project TodoAssistant.xcodeproj -scheme TodoAssistantUnitTests \
  -destination 'platform=macOS,arch=arm64' \
  -only-testing:TodoAssistantUnitTests/PromptContextTests 2>&1 | tail -40
```
Expected: FAIL — compile error, `contextForPrompt(userPrompt:tasks:)`, `keywords`, `isEmptyContext` do not exist.

- [ ] **Step 3: Rewrite PromptContext with the new builder**

Replace the entire contents of `TodoAssistant/TodoAssistant/Providers/PromptContext.swift` with:

```swift
import Foundation

/// Shapes todo-list text injected into LLM prompts.
///
/// Per turn we send only *active* tasks. Tasks whose text overlaps the user's
/// message are expanded with their subtask / sub-subtask detail (up to `maxExpanded`);
/// everything else is a single title line. Completed tasks collapse to a count.
enum PromptContext {

    /// Max number of tasks expanded to full subtask detail in one turn.
    static let maxExpanded = 8

    private static let stopWords: Set<String> = [
        "the", "a", "an", "to", "with", "and", "or", "for", "in", "on",
        "at", "by", "of", "is", "it", "be", "do", "has", "was", "not",
        "i", "am", "im", "my", "me", "we", "you", "this", "that",
    ]

    private enum Detail { case compact, full }

    // MARK: - Public API

    /// Returns true when the context carries no actionable (active) tasks.
    static func isEmptyContext(_ context: String) -> Bool {
        context == "No tasks." || context.hasPrefix("No active tasks")
    }

    /// Builds the per-turn task context for the given user message.
    static func contextForPrompt(userPrompt: String, tasks: [TodoTask]) -> String {
        let active = tasks.filter { $0.status != .completed }
        let completedCount = tasks.count - active.count

        if active.isEmpty {
            return completedCount > 0
                ? "No active tasks. (\(completedCount) completed)"
                : "No tasks."
        }

        let kw = keywords(from: userPrompt)
        let expandedIDs: Set<UUID>
        if kw.isEmpty {
            expandedIDs = []
        } else {
            expandedIDs = Set(
                active
                    .map { ($0.id, relevanceScore(task: $0, keywords: kw)) }
                    .filter { $0.1 > 0 }
                    .sorted { $0.1 > $1.1 }
                    .prefix(maxExpanded)
                    .map { $0.0 }
            )
        }

        var lines: [String] = []
        for t in active {
            lines += renderTask(t, detail: expandedIDs.contains(t.id) ? .full : .compact)
        }
        if completedCount > 0 {
            lines.append("(+\(completedCount) completed, hidden)")
        }
        return lines.joined(separator: "\n")
    }

    /// Full, unfiltered list — used by the `getStatus` tool and any "show everything" path.
    static func buildSummary(from tasks: [TodoTask]) -> String {
        if tasks.isEmpty { return "No tasks." }
        var lines: [String] = []
        for t in tasks {
            let shortTaskID = String(t.id.uuidString.prefix(8))
            let progress = t.subtasks.isEmpty
                ? ""
                : " (\(t.subtasks.filter { $0.status == .completed }.count)/\(t.subtasks.count) done)"
            lines.append("(taskID=\(shortTaskID)) \(t.description) [\(t.status.rawValue)]\(progress)")
            for s in t.subtasks {
                let shortSubID = String(s.id.uuidString.prefix(8))
                let subProgress = s.subsubtasks.isEmpty
                    ? ""
                    : " (\(s.subsubtasks.filter { $0.status == .completed }.count)/\(s.subsubtasks.count) done)"
                lines.append("  (taskID=\(shortTaskID), subtaskID=\(shortSubID)) \(s.description) [\(s.status.rawValue)]\(subProgress)")
                for ss in s.subsubtasks {
                    let shortSsubID = String(ss.id.uuidString.prefix(8))
                    lines.append("    (taskID=\(shortTaskID), subtaskID=\(shortSubID), subsubtaskID=\(shortSsubID)) \(ss.description) [\(ss.status.rawValue)]")
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Internals (exposed for unit tests)

    static func keywords(from prompt: String) -> Set<String> {
        let tokens = prompt.lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
            .filter { $0.count > 2 && !stopWords.contains($0) }
        return Set(tokens)
    }

    static func relevanceScore(task: TodoTask, keywords: Set<String>) -> Int {
        var haystack = task.description.lowercased()
        for s in task.subtasks {
            haystack += " " + s.description.lowercased()
            for ss in s.subsubtasks {
                haystack += " " + ss.description.lowercased()
            }
        }
        return keywords.reduce(0) { $0 + (haystack.contains($1) ? 1 : 0) }
    }

    // MARK: - Rendering

    private static func renderTask(_ t: TodoTask, detail: Detail) -> [String] {
        let id = String(t.id.uuidString.prefix(8))
        let progress = t.subtasks.isEmpty
            ? ""
            : " (\(t.subtasks.filter { $0.status == .completed }.count)/\(t.subtasks.count))"
        var lines = ["\(symbol(t.status)) (taskID=\(id)) \(t.description)\(progress)"]
        guard detail == .full else { return lines }

        for s in t.subtasks where s.status != .completed {
            let sid = String(s.id.uuidString.prefix(8))
            let sProgress = s.subsubtasks.isEmpty
                ? ""
                : " (\(s.subsubtasks.filter { $0.status == .completed }.count)/\(s.subsubtasks.count))"
            lines.append("  \(symbol(s.status)) (taskID=\(id), subtaskID=\(sid)) \(s.description)\(sProgress)")
            for ss in s.subsubtasks where ss.status != .completed {
                let ssid = String(ss.id.uuidString.prefix(8))
                lines.append("    \(symbol(ss.status)) (taskID=\(id), subtaskID=\(sid), subsubtaskID=\(ssid)) \(ss.description)")
            }
        }
        return lines
    }

    private static func symbol(_ status: TaskStatus) -> String {
        switch status {
        case .open: return "⬜"
        case .inProgress: return "🟡"
        case .completed: return "✅"
        }
    }
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run:
```bash
cd TodoAssistant
xcodebuild test -project TodoAssistant.xcodeproj -scheme TodoAssistantUnitTests \
  -destination 'platform=macOS,arch=arm64' \
  -only-testing:TodoAssistantUnitTests/PromptContextTests 2>&1 | tail -40
```
Expected: PASS — all `PromptContextTests` green.

- [ ] **Step 5: Commit**

```bash
git add TodoAssistant/TodoAssistant/Providers/PromptContext.swift \
        TodoAssistant/TodoAssistantUnitTests/PromptContextTests.swift
git commit -m "feat(context): relevance-filtered, completed-eliding prompt context builder"
```

---

## Task 2: Split SystemPrompt into cacheable static rules + dynamic context

**Files:**
- Modify: `TodoAssistant/TodoAssistant/Providers/SystemPrompt.swift`
- Test: `TodoAssistant/TodoAssistantUnitTests/PromptContextTests.swift` (add cases)

- [ ] **Step 1: Add failing tests for the split API**

Append these methods inside the `PromptContextTests` class in `TodoAssistant/TodoAssistantUnitTests/PromptContextTests.swift`:

```swift
    func testSystemPrompt_buildComposesStaticThenDynamic() {
        let built = SystemPrompt.build(todoContext: "⬜ (taskID=abcd1234) buy milk")
        XCTAssertTrue(built.contains("CASE 1"), "static rules present")
        XCTAssertTrue(built.contains("buy milk"), "dynamic task list present")
        let staticIdx = built.range(of: "CASE 1")!.lowerBound
        let dynamicIdx = built.range(of: "buy milk")!.lowerBound
        XCTAssertLessThan(staticIdx, dynamicIdx, "static rules precede the task list (cache prefix order)")
    }

    func testSystemPrompt_staticRulesAreConstant() {
        XCTAssertEqual(SystemPrompt.staticRules, SystemPrompt.staticRules)
        XCTAssertFalse(SystemPrompt.staticRules.contains("buy milk"))
        XCTAssertTrue(SystemPrompt.staticRules.contains("CASE 1"))
    }

    func testSystemPrompt_dynamicContext_emptyAddsCreateGuidance() {
        let dyn = SystemPrompt.dynamicContext(todoContext: "No tasks.")
        XCTAssertTrue(dyn.contains("EMPTY"))
        XCTAssertTrue(dyn.contains("addTask"))
    }

    func testSystemPrompt_dynamicContext_completedOnlyAlsoAddsCreateGuidance() {
        let dyn = SystemPrompt.dynamicContext(todoContext: "No active tasks. (3 completed)")
        XCTAssertTrue(dyn.contains("addTask"), "completed-only list is still treated as empty")
    }
```

- [ ] **Step 2: Run to verify failure**

Run:
```bash
cd TodoAssistant
xcodebuild test -project TodoAssistant.xcodeproj -scheme TodoAssistantUnitTests \
  -destination 'platform=macOS,arch=arm64' \
  -only-testing:TodoAssistantUnitTests/PromptContextTests 2>&1 | tail -40
```
Expected: FAIL — `SystemPrompt.staticRules` and `SystemPrompt.dynamicContext` do not exist.

- [ ] **Step 3: Rewrite SystemPrompt**

Replace the entire contents of `TodoAssistant/TodoAssistant/Providers/SystemPrompt.swift` with:

```swift
import Foundation

/// Builds the LLM system prompt. The rules are constant and cacheable; the task
/// list is appended as a separate, per-turn dynamic section.
enum SystemPrompt {

    /// Constant behavioural rules. Safe to mark as a prompt-cache prefix — it never
    /// changes between turns or tool-loop iterations.
    static let staticRules: String = """
    You manage a todo list by calling tools. You MUST call tools to make changes.
    Tasks can have subtasks, and subtasks can have sub-subtasks.

    Read the user's message and follow the FIRST matching case:

    CASE 1 — User FINISHED/COMPLETED/DID something (e.g. "I talked with X", "done with Y", "finished Z"):
    → For a sub-subtask: call setStatus with taskID, subtaskID, subsubtaskID, status="completed"
    → For a subtask: call completeSubtask with taskID and subtaskID
    → For a whole task (no subtasks): call completeTask with taskID
    → If multiple items were completed (e.g. "I talked with X and Y"), call the completion tool for EACH person/item.
    → Only complete what the user explicitly mentions. Do NOT touch other items.

    CASE 2 — User STARTED something (e.g. "I'm working on X", "started Y", "starting on X"):
    → If the task ALREADY EXISTS in CURRENT TASKS: Call setStatus with taskID and status="in_progress"
    → If the task does NOT EXIST in CURRENT TASKS: Call addTask to create it, then call setStatus with status="in_progress"
    → IMPORTANT: Do NOT use setStatus to mark things as complete. ALWAYS use completeTask or completeSubtask for finishing things.

    CASE 3 — User has NEW INFO about an existing item (e.g. "X won't be available until Y", "X needs to cover Y"):
    → Call updateItem with taskID, subtaskID (if subtask), subsubtaskID (if sub-subtask), and newDescription with the FULL updated text
    → newDescription must be a complete description. Example: subtask "talk with alon" + "alon available sunday" → newDescription="talk with alon (available sunday)"
    → IMPORTANT: When updating a subtask, you MUST include subtaskID. When updating a sub-subtask, include both subtaskID AND subsubtaskID.
    → If delayed/blocked/skipped: ALSO call setStatus with status="open" (make 2 separate tool calls)

    CASE 4 — User wants to PAUSE/DELAY/SKIP/BLOCK an item (e.g. "let's skip X", "pause Y", "X is blocked"):
    → Call setStatus with taskID (and subtaskID/subsubtaskID as needed) and status="open"

    CASE 5 — User wants a NEW TASK with MULTIPLE steps or people:
    → Call addTask with taskDescription AND subtasks array (ONLY if the task does NOT exist in CURRENT TASKS)
    → Example: "Remind me to onboard the new hires, specifically alon and david" → addTask(taskDescription="onboard new hires", subtasks=["alon", "david"])
    → Example: "fix Y — first A, then B, then C" → addTask(taskDescription="fix Y", subtasks=["A", "B", "C"])

    CASE 6 — User wants to ADD STEPS to an EXISTING task (e.g. "X requires Y and Z", "also need to do Y for X", "X needs steps A then B"):
    → Call addSubtask for each new step using the existing task's taskID (if it already appears in CURRENT TASKS)
    → Example: "the bug requires me to talk with sarah first, then write the fix" → addSubtask(taskID, "talk with sarah"), addSubtask(taskID, "write the fix")
    → Example: "also need to add tests to the login task" → addSubtask(loginTaskID, "add tests")

    CASE 6b — User wants to ADD DETAILED STEPS to an EXISTING subtask:
    → Call addSubSubtask for each new sub-step using the existing task's taskID and subtaskID
    → Example: "the QA subtask requires testing login and testing payments" → addSubSubtask(taskID, subtaskID, "test login"), addSubSubtask(taskID, subtaskID, "test payments")

    CASE 7 — User wants a SIMPLE new task (ONLY if it does NOT exist in CURRENT TASKS):
    → Call addTask with just taskDescription
    → If the user has just completed a task and mentions new work, this is a new task — do NOT modify the completed one.

    RULES:
    - You MUST output tool calls to make changes. Never just reply with text or emojis.
    - If the user's message requires MULTIPLE tool calls, make ALL of them.
    - If the user's message contains multiple UNRELATED actions, you MUST generate multiple separate tool calls.
    - When operating on a subtask, ALWAYS pass both taskID AND subtaskID.
    - When operating on a sub-subtask, ALWAYS pass taskID, subtaskID, AND subsubtaskID.
    - Use the exact 8-character taskID/subtaskID/subsubtaskID strings shown in CURRENT TASKS.
    - The task list may show only the tasks relevant to your message. If you need an item that is not shown, call getStatus to list everything.
    - If the user's message is just "done" or "finished", call completeTask or completeSubtask on the currently in_progress item.
    - Never show IDs to the user in your text. Keep text replies brief with ✅.
    """

    /// Per-turn task list plus empty-list guidance. Changes every turn — not cached.
    static func dynamicContext(todoContext: String) -> String {
        var section = """
        CURRENT TASKS (status: ⬜ open, 🟡 in progress; counts shown as done/total):
        \(todoContext)
        """
        if PromptContext.isEmptyContext(todoContext) {
            section += """


            The task list is EMPTY. You MUST call addTask to create a new task.
            If the user mentions multiple people or steps, pass them as the subtasks array parameter.
            Do NOT call updateItem, completeTask, or completeSubtask on an empty list.
            """
        }
        return section
    }

    /// Combined single-string system prompt for providers that take a plain system string.
    static func build(todoContext: String) -> String {
        staticRules + "\n\n" + dynamicContext(todoContext: todoContext)
    }
}
```

- [ ] **Step 4: Run to verify pass**

Run:
```bash
cd TodoAssistant
xcodebuild test -project TodoAssistant.xcodeproj -scheme TodoAssistantUnitTests \
  -destination 'platform=macOS,arch=arm64' \
  -only-testing:TodoAssistantUnitTests/PromptContextTests 2>&1 | tail -40
```
Expected: PASS — all `PromptContextTests` green (Task 1 + Task 2 cases).

- [ ] **Step 5: Commit**

```bash
git add TodoAssistant/TodoAssistant/Providers/SystemPrompt.swift \
        TodoAssistant/TodoAssistantUnitTests/PromptContextTests.swift
git commit -m "feat(prompt): split system prompt into cacheable static rules + dynamic task list"
```

---

## Task 3: Build the filtered context once per turn in PanelContentView

**Files:**
- Modify: `TodoAssistant/TodoAssistant/PanelContentView.swift:92-97`

This file is excluded from the unit-test target, so verification is a compile + manual run.

- [ ] **Step 1: Replace the context source**

In `TodoAssistant/TodoAssistant/PanelContentView.swift`, find (around lines 92–97):

```swift
                let (todoContext, provider) = try await Task { @MainActor [weak self] in
                    guard let self else { throw CancellationError() }
                    let ctx = try await self.storeVM.promptSummary()
                    let p = self.getOrCreateProvider()
                    return (ctx, p)
                }.value
```

Replace with:

```swift
                let (todoContext, provider) = try await Task { @MainActor [weak self] in
                    guard let self else { throw CancellationError() }
                    // Build a small, relevance-filtered context for THIS message instead of
                    // dumping the whole tree. storeVM.tasks is the in-memory source of truth.
                    let ctx = PromptContext.contextForPrompt(userPrompt: prompt, tasks: self.storeVM.tasks)
                    let p = self.getOrCreateProvider()
                    return (ctx, p)
                }.value
```

- [ ] **Step 2: Build the app target to verify it compiles**

Run:
```bash
cd /Users/adarzandberg/Projects/todo-assistant && ./build.sh 2>&1 | tail -25
```
Expected: `Swift compilation succeeded` / build completes with no errors referencing `PanelContentView.swift`.

- [ ] **Step 3: Commit**

```bash
git add TodoAssistant/TodoAssistant/PanelContentView.swift
git commit -m "feat(panel): send relevance-filtered context per turn"
```

---

## Task 4: Claude — build system once per turn with prompt caching

**Files:**
- Modify: `TodoAssistant/TodoAssistant/Providers/ClaudeProvider.swift:31-132`

`ClaudeProvider` is excluded from the unit-test target; verify by compiling and (if a key is configured) a manual send.

- [ ] **Step 1: Build the system block array once in `respond` and pass it down**

In `TodoAssistant/TodoAssistant/Providers/ClaudeProvider.swift`, change `respond(to:todoContext:)` so the system blocks are built once before the iteration loop. Replace:

```swift
        var messages = conversationMessages

        for iteration in 0..<Self.maxIterations {
            let response = try await callAPI(messages: messages, todoContext: todoContext)
```

with:

```swift
        var messages = conversationMessages

        // Built once per turn: identical across every tool-loop iteration, so the static
        // block is cache-hit on iterations 2..n and on later turns within the cache TTL.
        let system = Self.systemBlocks(todoContext: todoContext)

        for iteration in 0..<Self.maxIterations {
            let response = try await callAPI(messages: messages, system: system)
```

- [ ] **Step 2: Update `callAPI` to accept prebuilt system blocks**

Replace the `callAPI` signature and body's `system` line. Change:

```swift
    private func callAPI(messages: [[String: Any]], todoContext: String) async throws -> [String: Any] {
```
to:
```swift
    private func callAPI(messages: [[String: Any]], system: [[String: Any]]) async throws -> [String: Any] {
```

Then within the same function replace:

```swift
        let body: [String: Any] = [
            "model": model,
            "max_tokens": 1024,
            "system": SystemPrompt.build(todoContext: todoContext),
            "messages": messages,
            "tools": ToolSchemas.claude,
        ]
```
with:
```swift
        let body: [String: Any] = [
            "model": model,
            "max_tokens": 1024,
            "system": system,
            "messages": messages,
            "tools": ToolSchemas.claude,
        ]
```

- [ ] **Step 3: Add the `systemBlocks` builder**

Add this static method to `ClaudeProvider` (e.g. directly above `callAPI`):

```swift
    /// Two system blocks: a cached static-rules prefix and a per-turn task-list block.
    /// `cache_control` on the first block lets Anthropic reuse it across iterations/turns.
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
```

- [ ] **Step 4: Build to verify it compiles**

Run:
```bash
cd /Users/adarzandberg/Projects/todo-assistant && ./build.sh 2>&1 | tail -25
```
Expected: build succeeds, no errors in `ClaudeProvider.swift`.

- [ ] **Step 5: Commit**

```bash
git add TodoAssistant/TodoAssistant/Providers/ClaudeProvider.swift
git commit -m "perf(claude): build system once per turn, cache static rules block"
```

---

## Task 5: Apple Intelligence — refresh context every turn, drop greeting gating

**Files:**
- Modify: `TodoAssistant/TodoAssistant/Providers/FoundationModelProvider.swift:23-76`

`FoundationModelProvider` is excluded from the unit-test target; verify by compiling and (on an Apple-Intelligence-capable machine) a manual run.

- [ ] **Step 1: Embed the pre-filtered context on every turn**

In `TodoAssistant/TodoAssistant/Providers/FoundationModelProvider.swift`, replace the whole `fullPrompt` construction block:

```swift
        let fullPrompt: String
        if isFirstPrompt {
            isFirstPrompt = false
            let context = PromptContext.contextForPrompt(userPrompt: prompt, rawSummary: todoContext)
            if context.isEmpty {
                fullPrompt = prompt
                flog.info("FM: conversational prompt — skipped todo context (\(todoContext.count) chars not sent)", category: "FM")
            } else {
                fullPrompt = """
                    Current todo list:
                    \(context)

                    \(prompt)
                    """
                flog.info("FM: first prompt with \(context.count) chars of todo context", category: "FM")
            }
        } else {
            fullPrompt = prompt
        }
```

with:

```swift
        // `todoContext` arrives pre-filtered (PanelContentView) and small, so we re-send it
        // every turn. This keeps the on-device model in sync with tool mutations instead of
        // relying on stale first-turn context.
        let fullPrompt: String
        if PromptContext.isEmptyContext(todoContext) {
            fullPrompt = prompt
            flog.info("FM: empty task list — sending prompt only", category: "FM")
        } else {
            fullPrompt = """
                Current todo list:
                \(todoContext)

                \(prompt)
                """
            flog.info("FM: prompt with \(todoContext.count) chars of todo context", category: "FM")
        }
```

- [ ] **Step 2: Remove the now-unused first-prompt flag**

The `isFirstPrompt` field is no longer read for context decisions. It is still assigned in `respond` (session creation), `resetSession`, and the retry path. Leaving the assignments is harmless, but the declaration becomes dead state. Remove the stored property and its assignments:

Delete the declaration line:
```swift
    private var isFirstPrompt = true
```

In `respond`, inside `if session == nil { ... }`, delete:
```swift
            isFirstPrompt = true
```

In the `catch` retry branch, delete:
```swift
            isFirstPrompt = true
```

In `resetSession()`, delete:
```swift
        isFirstPrompt = true
```

- [ ] **Step 3: Build to verify it compiles**

Run:
```bash
cd /Users/adarzandberg/Projects/todo-assistant && ./build.sh 2>&1 | tail -25
```
Expected: build succeeds with no `isFirstPrompt` / `contextForPrompt` errors in `FoundationModelProvider.swift`.

- [ ] **Step 4: Commit**

```bash
git add TodoAssistant/TodoAssistant/Providers/FoundationModelProvider.swift
git commit -m "fix(fm): refresh filtered context every turn, drop stale first-prompt gating"
```

---

## Task 6: Full regression run + manual smoke

**Files:** none (verification only).

- [ ] **Step 1: Run the whole unit-test target**

Run:
```bash
cd /Users/adarzandberg/Projects/todo-assistant/TodoAssistant
xcodebuild test -project TodoAssistant.xcodeproj -scheme TodoAssistantUnitTests \
  -destination 'platform=macOS,arch=arm64' 2>&1 | tail -40
```
Expected: PASS — `PromptContextTests`, `ToolExecutorTests`, `TodoStoreTests` all green. (The other suites are unaffected by these changes; confirm none regressed.)

- [ ] **Step 2: LLM harness smoke (Ollama or a configured provider)**

If Ollama is running locally, run the end-to-end suite to confirm tool accuracy survived the smaller context:
```bash
cd /Users/adarzandberg/Projects/todo-assistant
./run-tests.sh --provider ollama --model llama3.2 --runs 1 2>&1 | tail -40
```
Expected: pass rate consistent with the pre-change baseline (the suite seeds small task lists, so relevance filtering should expand the relevant task every time).

- [ ] **Step 3: Manual app smoke**

Run:
```bash
cd /Users/adarzandberg/Projects/todo-assistant && ./build.sh 2>&1 | tail -5
open "build/Todo Assistant.app"
```
Manually verify, using a list with many tasks:
- "hi" → fast reply, no tool calls, log shows a small context char count (not 40k).
- "I finished <a specific task name>" → that task completes; log shows the matched task expanded.
- Adding/completing then a follow-up turn → context reflects the mutation (no stale IDs).

- [ ] **Step 4: Final commit (if any doc/log tweaks)**

```bash
git add -A
git commit -m "test: regression + smoke for context optimization" --allow-empty
```

---

## Self-Review notes

- **Spec coverage:** drop-everything-per-turn → Tasks 1+3; completed elision → Task 1; tiering/relevance → Task 1; remove arbitrary truncation (`maxTodoContextChars`) → Task 1 (deleted); remove conversational special-case → Task 1 (deleted) + Task 5 (FM no longer skips, relies on small default); Claude build-once → Task 4; Anthropic prompt caching → Tasks 2+4; FM staleness → Task 5; prompt/ID-format mismatch text fix → Task 2 (`staticRules` now says "8-character … shown").
- **Deferred (not in this cut):** index-style ID labels and `getStatus`/read-tool for FM (#8, #12 from the review). The static rules now tell the model to call `getStatus` when an item isn't shown — that read path already exists for the cloud providers via `ToolExecutor`. FM has no `getStatus` tool; if FM accuracy on unmatched items proves insufficient in Step-3 smoke, add a `GetTaskDetailsTool` to FM's session as a follow-up.
- **Type consistency:** `contextForPrompt(userPrompt:tasks:)`, `isEmptyContext(_:)`, `keywords(from:)`, `relevanceScore(task:keywords:)`, `SystemPrompt.staticRules`, `SystemPrompt.dynamicContext(todoContext:)`, `ClaudeProvider.systemBlocks(todoContext:)`, `callAPI(messages:system:)` — names are used identically across all tasks.
```
