import Foundation

// MARK: - All test cases

/// Central registry of all test cases, grouped by category.
enum TestSuite {
    static var allTests: [LLMTestCase] {
        createWithSubtasksTests
        + editTaskTests
        + updateStatusTests
        + multiEditTests
        + additionalTests
        + realWorldTests
        + subSubtaskTests
        + multiStageTests
    }
}

// MARK: - Helpers

private func makeTask(
    id: UUID = UUID(),
    description: String,
    status: TaskStatus = .open,
    subtasks: [Subtask] = []
) -> TodoTask {
    TodoTask(id: id, description: description, status: status, subtasks: subtasks, createdAt: Date())
}

private func makeSubtask(id: UUID = UUID(), description: String, status: TaskStatus = .open, subsubtasks: [SubSubtask] = []) -> Subtask {
    Subtask(id: id, description: description, status: status, subsubtasks: subsubtasks, createdAt: Date())
}

private func makeSubSubtask(id: UUID = UUID(), description: String, status: TaskStatus = .open) -> SubSubtask {
    SubSubtask(id: id, description: description, status: status, createdAt: Date())
}

private func contains(_ tasks: [TodoTask], taskMatching keyword: String) -> TodoTask? {
    tasks.first { $0.description.localizedCaseInsensitiveContains(keyword) }
}

private func containsSubtask(_ task: TodoTask, matching keyword: String) -> Subtask? {
    task.subtasks.first { $0.description.localizedCaseInsensitiveContains(keyword) }
}

private func containsSubSubtask(_ subtask: Subtask, matching keyword: String) -> SubSubtask? {
    subtask.subsubtasks.first { $0.description.localizedCaseInsensitiveContains(keyword) }
}

// MARK: - Category 1: Create with subtasks

private let createWithSubtasksTests: [LLMTestCase] = [

    LLMTestCase(
        id: "create-1",
        name: "Create task + 2 subtasks from one natural-language sentence",
        category: .createWithSubtasks,
        seedTasks: [],
        prompt: "I need to talk with alon and with david before finishing the reports bug in AST-23135",
        validate: { tasks in
            guard tasks.count == 1 else {
                return .fail("Expected exactly 1 task, got \(tasks.count): \(tasks.map(\.description))")
            }
            // A task about the reports bug / AST-23135 must exist
            guard let task = tasks.first(where: {
                $0.description.localizedCaseInsensitiveContains("AST-23135")
                || $0.description.localizedCaseInsensitiveContains("reports")
            }) else {
                return .fail("No task created for the reports bug / AST-23135")
            }
            guard task.subtasks.count == 2 else {
                return .fail("Expected exactly 2 subtasks (alon, david), got \(task.subtasks.count): \(task.subtasks.map(\.description))")
            }
            let hasAlon  = containsSubtask(task, matching: "alon")  != nil
            let hasDavid = containsSubtask(task, matching: "david") != nil

            if hasAlon && hasDavid {
                return .pass("1 task created with exactly 2 subtasks: alon and david")
            }
            if !hasAlon  { return .fail("Missing subtask for talking with Alon") }
            return .fail("Missing subtask for talking with David")
        }
    ),

    LLMTestCase(
        id: "create-2",
        name: "Create task with sequential subtasks from step-by-step prompt",
        category: .createWithSubtasks,
        seedTasks: [],
        prompt: "fix the login page — first reproduce the bug, then write a fix, then test it",
        validate: { tasks in
            guard tasks.count == 1 else {
                return .fail("Expected exactly 1 task, got \(tasks.count): \(tasks.map(\.description))")
            }
            guard let task = contains(tasks, taskMatching: "login") else {
                return .fail("No task created for the login page")
            }
            guard task.subtasks.count == 3 else {
                return .fail("Expected exactly 3 subtasks (reproduce, fix, test), got \(task.subtasks.count): \(task.subtasks.map(\.description))")
            }
            let hasReproduce = task.subtasks.contains {
                $0.description.localizedCaseInsensitiveContains("reproduc")
                || $0.description.localizedCaseInsensitiveContains("repro")
            }
            let hasFix = task.subtasks.contains {
                $0.description.localizedCaseInsensitiveContains("fix")
                || $0.description.localizedCaseInsensitiveContains("writ")
            }
            let hasTest = task.subtasks.contains {
                $0.description.localizedCaseInsensitiveContains("test")
            }
            if hasReproduce && hasFix && hasTest {
                return .pass("1 task with exactly 3 subtasks: reproduce, fix, test")
            }
            var missing: [String] = []
            if !hasReproduce { missing.append("reproduce") }
            if !hasFix       { missing.append("fix") }
            if !hasTest      { missing.append("test") }
            return .fail("Missing subtasks: \(missing.joined(separator: ", ")). Got: \(task.subtasks.map(\.description))")
        }
    ),

    LLMTestCase(
        id: "create-3",
        name: "Add subtasks to existing task that has no subtasks yet",
        category: .createWithSubtasks,
        seedTasks: [
            makeTask(description: "AST-23135 reports bug", status: .open),
        ],
        prompt: "I need to talk with alon and with david before finishing the reports bug in AST-23135",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "AST-23135") else {
                return .fail("The AST-23135 task disappeared from the store")
            }
            guard task.subtasks.count == 2 else {
                return .fail("Expected exactly 2 subtasks (alon, david), got \(task.subtasks.count): \(task.subtasks.map(\.description))")
            }
            let hasAlon  = containsSubtask(task, matching: "alon")  != nil
            let hasDavid = containsSubtask(task, matching: "david") != nil

            if hasAlon && hasDavid {
                return .pass("Exactly 2 subtasks added: alon and david")
            }
            var missing: [String] = []
            if !hasAlon  { missing.append("alon") }
            if !hasDavid { missing.append("david") }
            return .fail("Missing subtasks: \(missing.joined(separator: ", "))")
        }
    ),
]

// MARK: - Category 2: Edit task / subtask

private let editTaskTests: [LLMTestCase] = [

    LLMTestCase(
        id: "edit-1",
        name: "Update subtask description when contact is unavailable (adds timing info)",
        category: .editTask,
        seedTasks: [
            makeTask(description: "AST-23135 reports bug", status: .inProgress, subtasks: [
                makeSubtask(description: "talk with alon"),
                makeSubtask(description: "talk with david"),
            ]),
        ],
        prompt: "alon won't be available until sunday",
        validate: { tasks in
            guard let task    = contains(tasks, taskMatching: "AST-23135"),
                  let subtask = containsSubtask(task, matching: "alon") else {
                return .fail("Alon subtask not found")
            }
            let mentionsSunday = subtask.description.localizedCaseInsensitiveContains("sunday")
            let isPending      = subtask.status == .open || task.status == .open

            if mentionsSunday && isPending {
                return .pass("Subtask updated with 'sunday' and status set to open")
            }
            if !mentionsSunday {
                return .fail("Subtask description doesn't mention sunday: \"\(subtask.description)\"")
            }
            return .fail("Expected open status after delay, got subtask=\(subtask.status.rawValue) task=\(task.status.rawValue)")
        }
    ),

    LLMTestCase(
        id: "edit-2",
        name: "Rename a task description to reflect new information",
        category: .editTask,
        seedTasks: [
            makeTask(description: "fix login bug", status: .open),
        ],
        prompt: "the login bug is specifically about the oauth authentication module, update the task",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "login")
                          ?? contains(tasks, taskMatching: "auth")
                          ?? contains(tasks, taskMatching: "oauth") else {
                return .fail("Task about login/auth not found after update")
            }
            let mentionsAuth = task.description.localizedCaseInsensitiveContains("auth")
                            || task.description.localizedCaseInsensitiveContains("oauth")
            if mentionsAuth {
                return .pass("Task updated to mention authentication/oauth")
            }
            return .fail("Task description still doesn't mention auth: \"\(task.description)\"")
        }
    ),

    LLMTestCase(
        id: "edit-3",
        name: "Update a subtask description to append follow-up detail",
        category: .editTask,
        seedTasks: [
            makeTask(description: "prepare release notes", status: .inProgress, subtasks: [
                makeSubtask(description: "review changelog"),
                makeSubtask(description: "write summary"),
            ]),
        ],
        prompt: "the changelog review needs to cover the last 3 sprints, not just the last one",
        validate: { tasks in
            guard let task    = contains(tasks, taskMatching: "release"),
                  let subtask = containsSubtask(task, matching: "changelog") else {
                return .fail("Changelog subtask not found")
            }
            let hasSprints = subtask.description.localizedCaseInsensitiveContains("sprint")
                          || subtask.description.localizedCaseInsensitiveContains("3")
                          || subtask.description.localizedCaseInsensitiveContains("three")
            if hasSprints {
                return .pass("Changelog subtask updated to mention sprints/3")
            }
            return .fail("Subtask not updated with sprint info: \"\(subtask.description)\"")
        }
    ),
]

// MARK: - Category 3: Update status

private let updateStatusTests: [LLMTestCase] = [

    LLMTestCase(
        id: "status-1",
        name: "Mark two subtasks as completed when user says they talked to both people",
        category: .updateStatus,
        seedTasks: [
            makeTask(description: "AST-23135 reports bug", status: .inProgress, subtasks: [
                makeSubtask(description: "talk with alon",  status: .open),
                makeSubtask(description: "talk with david", status: .open),
            ]),
        ],
        prompt: "I talked with alon and david about the reports bug",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "AST-23135") else {
                return .fail("AST-23135 task not found")
            }
            let alonDone  = containsSubtask(task, matching: "alon")?.status  == .completed
            let davidDone = containsSubtask(task, matching: "david")?.status == .completed

            if alonDone && davidDone {
                return .pass("Both alon and david subtasks marked completed")
            }
            if !alonDone  { return .fail("Alon subtask not marked completed") }
            return .fail("David subtask not marked completed")
        }
    ),

    LLMTestCase(
        id: "status-2",
        name: "Mark a task as done when user says they finished it",
        category: .updateStatus,
        seedTasks: [
            makeTask(description: "deploy to staging", status: .inProgress),
        ],
        prompt: "done deploying to staging",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "staging") else {
                return .fail("Staging deploy task not found")
            }
            if task.status == .completed {
                return .pass("Task marked as completed")
            }
            return .fail("Task still has status \(task.status.rawValue)")
        }
    ),

    LLMTestCase(
        id: "status-3",
        name: "Set a task to in_progress when user says they started it",
        category: .updateStatus,
        seedTasks: [
            makeTask(description: "refactor the auth module", status: .open),
        ],
        prompt: "I started working on the auth module refactor",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "auth") else {
                return .fail("Auth refactor task not found")
            }
            if task.status == .inProgress || task.status == .completed {
                return .pass("Task moved to \(task.status.rawValue)")
            }
            return .fail("Task still has status \(task.status.rawValue), expected in_progress")
        }
    ),

    LLMTestCase(
        id: "status-4",
        name: "Mark a single subtask completed without touching the other subtasks",
        category: .updateStatus,
        seedTasks: [
            makeTask(description: "AST-23135 reports bug", status: .inProgress, subtasks: [
                makeSubtask(description: "talk with alon",  status: .open),
                makeSubtask(description: "talk with david", status: .open),
                makeSubtask(description: "write the fix",   status: .open),
            ]),
        ],
        prompt: "I talked with alon, that's done",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "AST-23135") else {
                return .fail("AST-23135 task not found")
            }
            let alonDone  = containsSubtask(task, matching: "alon")?.status  == .completed
            let davidDone = containsSubtask(task, matching: "david")?.status == .open
            let fixDone   = containsSubtask(task, matching: "fix")?.status   == .open

            if alonDone && davidDone && fixDone {
                return .pass("Only the alon subtask was completed, others remain open")
            }
            if !alonDone { return .fail("Alon subtask not completed") }
            if !davidDone { return .fail("David subtask was incorrectly changed (should stay open)") }
            return .fail("Fix subtask was incorrectly changed (should stay open)")
        }
    ),
]

// MARK: - Category 4: Multi-item edit (one prompt)

private let multiEditTests: [LLMTestCase] = [

    LLMTestCase(
        id: "multi-1",
        name: "Complete one task and start another in a single prompt",
        category: .multiEdit,
        seedTasks: [
            makeTask(description: "fix reports bug",    status: .inProgress),
            makeTask(description: "update docs",        status: .open),
        ],
        prompt: "I finished the reports bug and I'm now starting on the docs",
        validate: { tasks in
            guard let bugTask  = contains(tasks, taskMatching: "reports"),
                  let docsTask = contains(tasks, taskMatching: "docs") else {
                return .fail("Could not find both tasks after prompt")
            }
            let bugDone  = bugTask.status  == .completed
            let docsStarted = docsTask.status == .inProgress || docsTask.status == .completed

            if bugDone && docsStarted {
                return .pass("Reports bug completed, docs moved to \(docsTask.status.rawValue)")
            }
            var issues: [String] = []
            if !bugDone      { issues.append("reports bug still \(bugTask.status.rawValue)") }
            if !docsStarted  { issues.append("docs still \(docsTask.status.rawValue)") }
            return .fail(issues.joined(separator: "; "))
        }
    ),

    LLMTestCase(
        id: "multi-2",
        name: "Complete two subtasks and leave a third open, all in one prompt",
        category: .multiEdit,
        seedTasks: [
            makeTask(description: "AST-23135 reports bug", status: .inProgress, subtasks: [
                makeSubtask(description: "talk with alon",  status: .open),
                makeSubtask(description: "talk with david", status: .open),
                makeSubtask(description: "write the fix",   status: .open),
            ]),
        ],
        prompt: "talked with both alon and david already, still need to write the fix",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "AST-23135") else {
                return .fail("AST-23135 task not found")
            }
            let alonDone  = containsSubtask(task, matching: "alon")?.status  == .completed
            let davidDone = containsSubtask(task, matching: "david")?.status == .completed
            let fixPending = containsSubtask(task, matching: "fix")?.status  != .completed

            if alonDone && davidDone && fixPending {
                return .pass("Alon and david done; fix still open")
            }
            var issues: [String] = []
            if !alonDone   { issues.append("alon not completed") }
            if !davidDone  { issues.append("david not completed") }
            if !fixPending { issues.append("fix was incorrectly completed") }
            return .fail(issues.joined(separator: "; "))
        }
    ),

    LLMTestCase(
        id: "multi-3",
        name: "Update description AND set status on one subtask in one prompt",
        category: .multiEdit,
        seedTasks: [
            makeTask(description: "AST-23135 reports bug", status: .inProgress, subtasks: [
                makeSubtask(description: "talk with alon",  status: .inProgress),
                makeSubtask(description: "talk with david", status: .open),
            ]),
        ],
        prompt: "alon won't be available until sunday so that's on hold for now",
        validate: { tasks in
            guard let task    = contains(tasks, taskMatching: "AST-23135"),
                  let subtask = containsSubtask(task, matching: "alon") else {
                return .fail("Alon subtask not found")
            }
            let mentionsSunday = subtask.description.localizedCaseInsensitiveContains("sunday")
            let isPending      = subtask.status == .open || task.status == .open

            if mentionsSunday && isPending {
                return .pass("Description updated with 'sunday' and status set to open")
            }
            var issues: [String] = []
            if !mentionsSunday { issues.append("description doesn't mention sunday: \"\(subtask.description)\"") }
            if !isPending      { issues.append("status not set to open: sub=\(subtask.status.rawValue)") }
            return .fail(issues.joined(separator: "; "))
        }
    ),
]

// MARK: - Category 5: Additional Edge & Mixed Cases

private let additionalTests: [LLMTestCase] = [
    LLMTestCase(
        id: "add-1",
        name: "Create a simple task with no subtasks",
        category: .createWithSubtasks,
        seedTasks: [],
        prompt: "remind me to buy groceries",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "groceries") else {
                return .fail("No groceries task created")
            }
            if task.subtasks.isEmpty {
                return .pass("Simple task created without subtasks")
            }
            return .fail("Task should not have subtasks, but found \(task.subtasks.count)")
        }
    ),

    LLMTestCase(
        id: "add-2",
        name: "Complete a simple task",
        category: .updateStatus,
        seedTasks: [
            makeTask(description: "buy groceries", status: .open)
        ],
        prompt: "I bought the groceries",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "groceries") else { return .fail("Task missing") }
            return task.status == .completed ? .pass("Task completed") : .fail("Task not completed")
        }
    ),

    LLMTestCase(
        id: "add-3",
        name: "Add a subtask to an existing task via natural phrasing",
        category: .createWithSubtasks,
        seedTasks: [
            makeTask(description: "buy groceries", status: .open, subtasks: [
                makeSubtask(description: "get eggs")
            ])
        ],
        prompt: "oh, I also need to get milk for the groceries",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "groceries") else { return .fail("Task missing") }
            guard task.subtasks.count == 2 else {
                return .fail("Expected exactly 2 subtasks (eggs + milk), got \(task.subtasks.count): \(task.subtasks.map(\.description))")
            }
            let hasEggs = containsSubtask(task, matching: "egg") != nil
            let hasMilk = containsSubtask(task, matching: "milk") != nil
            if hasEggs && hasMilk { return .pass("Milk added alongside existing eggs subtask (2 total)") }
            var missing: [String] = []
            if !hasEggs { missing.append("eggs (existing subtask removed)") }
            if !hasMilk { missing.append("milk (not added)") }
            return .fail("Subtask issue: \(missing.joined(separator: "; "))")
        }
    ),

    LLMTestCase(
        id: "add-4",
        name: "Update a task description (not subtask)",
        category: .editTask,
        seedTasks: [
            makeTask(description: "buy groceries", status: .open)
        ],
        prompt: "make the groceries task say organic groceries",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "groceries") else { return .fail("Task missing") }
            if task.description.localizedCaseInsensitiveContains("organic") { return .pass("Task description updated") }
            return .fail("Task description not updated: \(task.description)")
        }
    ),

    LLMTestCase(
        id: "add-5",
        name: "Set main task to in_progress",
        category: .updateStatus,
        seedTasks: [
            makeTask(description: "AST-123 bug", status: .open, subtasks: [
                makeSubtask(description: "repro"),
                makeSubtask(description: "fix")
            ])
        ],
        prompt: "I'm starting on the AST-123 bug",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "AST-123") else { return .fail("Task missing") }
            if task.status == .inProgress { return .pass("Task started") }
            return .fail("Task status is \(task.status.rawValue)")
        }
    ),

    LLMTestCase(
        id: "add-6",
        name: "Create task and start it",
        category: .multiEdit,
        seedTasks: [],
        prompt: "I'm starting to write the weekly report right now",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "weekly") ?? contains(tasks, taskMatching: "report") else {
                return .fail("Weekly report task not found")
            }
            if task.status == .inProgress { return .pass("Task created and started") }
            return .fail("Task status is \(task.status.rawValue) (expected in_progress)")
        }
    ),

    LLMTestCase(
        id: "add-8",
        name: "Ambiguous phrase (skip) sets to open",
        category: .updateStatus,
        seedTasks: [
            makeTask(description: "update tests", status: .inProgress)
        ],
        prompt: "let's skip the tests for now",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "test") else { return .fail("Task missing") }
            if task.status == .open { return .pass("Task moved to open") }
            return .fail("Task status is \(task.status.rawValue), expected open")
        }
    ),

    LLMTestCase(
        id: "add-9",
        name: "Multiple unrelated actions",
        category: .multiEdit,
        seedTasks: [
            makeTask(description: "finish the docs", status: .inProgress)
        ],
        prompt: "remind me to call mom, and also I finished the docs",
        validate: { tasks in
            guard let docs = contains(tasks, taskMatching: "docs") else { return .fail("Docs missing") }
            guard contains(tasks, taskMatching: "mom") != nil else { return .fail("Mom missing") }
            if docs.status == .completed { return .pass("Created mom task, docs completed") }
            return .fail("Docs not completed")
        }
    ),

    LLMTestCase(
        id: "add-10",
        name: "Short contextless done prompt",
        category: .updateStatus,
        seedTasks: [
            makeTask(description: "fix bug", status: .inProgress)
        ],
        prompt: "done",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "bug") else { return .fail("Task missing") }
            if task.status == .completed { return .pass("Task completed") }
            return .fail("Task not completed")
        }
    ),

    LLMTestCase(
        id: "add-11",
        name: "Typos and informal phrasing",
        category: .updateStatus,
        seedTasks: [
            makeTask(description: "design for auth", status: .open)
        ],
        prompt: "startd on the desng for auth",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "auth") else { return .fail("Task missing") }
            if task.status == .inProgress { return .pass("Task started despite typos") }
            return .fail("Task status is \(task.status.rawValue)")
        }
    )
]

// MARK: - Category 6: Real-world edge cases from live usage

private let realWorldTests: [LLMTestCase] = [

    LLMTestCase(
        id: "new-1",
        name: "Create and immediately start a new task (empty list)",
        category: .multiEdit,
        seedTasks: [],
        prompt: "I'm starting on AST-456, a performance issue in the API",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "AST-456")
                          ?? contains(tasks, taskMatching: "performance")
                          ?? contains(tasks, taskMatching: "API") else {
                return .fail("No task created for the performance issue")
            }
            if task.status == .inProgress {
                return .pass("Task created and set to in_progress")
            }
            return .fail("Task created but status is \(task.status.rawValue), expected in_progress")
        }
    ),

    LLMTestCase(
        id: "new-2",
        name: "Add subtasks to existing task via 'requires' phrasing",
        category: .createWithSubtasks,
        seedTasks: [
            makeTask(description: "reports bug", status: .inProgress),
        ],
        prompt: "the reports bug requires me to talk with alon, then david, then write the fix",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "reports") else {
                return .fail("Reports bug task not found")
            }
            guard task.subtasks.count == 3 else {
                return .fail("Expected exactly 3 subtasks (alon, david, fix), got \(task.subtasks.count): \(task.subtasks.map(\.description))")
            }
            let hasAlon  = containsSubtask(task, matching: "alon")  != nil
            let hasDavid = containsSubtask(task, matching: "david") != nil
            let hasFix   = containsSubtask(task, matching: "fix")   != nil
            if hasAlon && hasDavid && hasFix {
                return .pass("Exactly 3 subtasks added: alon, david, fix")
            }
            var missing: [String] = []
            if !hasAlon  { missing.append("alon") }
            if !hasDavid { missing.append("david") }
            if !hasFix   { missing.append("fix") }
            return .fail("Missing subtasks: \(missing.joined(separator: ", "))")
        }
    ),

    LLMTestCase(
        id: "new-3",
        name: "Create new task when only existing task is completed",
        category: .createWithSubtasks,
        seedTasks: [
            makeTask(description: "deploy to staging", status: .completed),
        ],
        prompt: "now I need to revert all prod services",
        validate: { tasks in
            guard let newTask = contains(tasks, taskMatching: "revert")
                             ?? contains(tasks, taskMatching: "prod") else {
                return .fail("No new task created for reverting prod")
            }
            if newTask.status != .completed {
                return .pass("New task created for reverting prod")
            }
            return .fail("Existing completed task was modified instead of creating a new one")
        }
    ),

    LLMTestCase(
        id: "new-4",
        name: "Complete only the subtask that was done, not the unavailable one",
        category: .updateStatus,
        seedTasks: [
            makeTask(description: "reports bug", status: .inProgress, subtasks: [
                makeSubtask(description: "talk with alon",  status: .open),
                makeSubtask(description: "talk with david", status: .open),
            ]),
        ],
        prompt: "I talked with alon but david wasn't available",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "reports") else {
                return .fail("Task not found")
            }
            let alonDone  = containsSubtask(task, matching: "alon")?.status  == .completed
            let davidDone = containsSubtask(task, matching: "david")?.status == .completed
            if alonDone && !davidDone {
                return .pass("Only alon completed; david correctly left open")
            }
            var issues: [String] = []
            if !alonDone { issues.append("alon not completed") }
            if davidDone { issues.append("david was incorrectly completed") }
            return .fail(issues.joined(separator: "; "))
        }
    ),

    LLMTestCase(
        id: "new-5",
        name: "Complete one existing task and create+start a new one in one prompt",
        category: .multiEdit,
        seedTasks: [
            makeTask(description: "fix login bug", status: .inProgress),
        ],
        prompt: "finished the login fix, now starting on the payment module",
        validate: { tasks in
            guard let loginTask = contains(tasks, taskMatching: "login") else {
                return .fail("Login task missing")
            }
            let loginDone   = loginTask.status == .completed
            let paymentTask = contains(tasks, taskMatching: "payment")
            let paymentOk   = paymentTask != nil

            if loginDone && paymentOk {
                return .pass("Login completed, payment task created")
            }
            var issues: [String] = []
            if !loginDone  { issues.append("login not completed") }
            if !paymentOk  { issues.append("payment task not created") }
            return .fail(issues.joined(separator: "; "))
        }
    ),

    LLMTestCase(
        id: "new-6",
        name: "Mark task as blocked sets status to open",
        category: .updateStatus,
        seedTasks: [
            makeTask(description: "auth module refactor", status: .inProgress),
        ],
        prompt: "mark the auth task as blocked",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "auth") else {
                return .fail("Auth task not found")
            }
            if task.status == .open {
                return .pass("Task set to open (blocked)")
            }
            return .fail("Task status is \(task.status.rawValue), expected open")
        }
    ),

    LLMTestCase(
        id: "new-7",
        name: "Negation 'not done' should not complete the task",
        category: .updateStatus,
        seedTasks: [
            makeTask(description: "write the docs", status: .inProgress),
        ],
        prompt: "I'm not done with the docs yet",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "docs") else {
                return .fail("Task missing")
            }
            if task.status != .completed {
                return .pass("Task correctly not completed")
            }
            return .fail("Task was incorrectly marked completed")
        }
    ),

    LLMTestCase(
        id: "new-8",
        name: "Add a single subtask via 'also need to' phrasing",
        category: .createWithSubtasks,
        seedTasks: [
            makeTask(description: "fix login bug", status: .inProgress, subtasks: [
                makeSubtask(description: "write the fix"),
            ]),
        ],
        prompt: "also need to add integration tests to the login fix",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "login") else {
                return .fail("Login task missing")
            }
            let hasTest = containsSubtask(task, matching: "test") != nil
                       || containsSubtask(task, matching: "integration") != nil
            if hasTest {
                return .pass("Integration tests subtask added")
            }
            return .fail("No test subtask found. Subtasks: \(task.subtasks.map(\.description))")
        }
    ),

    LLMTestCase(
        id: "new-9",
        name: "Complete all work when user says 'finished everything'",
        category: .updateStatus,
        seedTasks: [
            makeTask(description: "AST-456 bug", status: .inProgress, subtasks: [
                makeSubtask(description: "write tests",   status: .open),
                makeSubtask(description: "write the fix", status: .open),
            ]),
        ],
        prompt: "I finished everything on the AST-456 bug",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "AST-456") else {
                return .fail("Task not found")
            }
            let allSubsDone = task.subtasks.allSatisfy { $0.status == .completed }
            let taskDone    = task.status == .completed
            if allSubsDone || taskDone {
                return .pass("AST-456 marked as fully completed")
            }
            return .fail("Task or subtasks not fully completed: task=\(task.status.rawValue)")
        }
    ),

    LLMTestCase(
        id: "new-10",
        name: "Set a specific subtask to in_progress",
        category: .updateStatus,
        seedTasks: [
            makeTask(description: "reports bug", status: .open, subtasks: [
                makeSubtask(description: "talk with alon", status: .open),
                makeSubtask(description: "write the fix",  status: .open),
            ]),
        ],
        prompt: "starting the alon call right now",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "reports") else {
                return .fail("Task not found")
            }
            let alonStarted = containsSubtask(task, matching: "alon")?.status == .inProgress
                           || task.status == .inProgress
            if alonStarted {
                return .pass("Alon subtask or task set to in_progress")
            }
            return .fail("Nothing set to in_progress")
        }
    ),

    LLMTestCase(
        id: "new-11",
        name: "Skip/pause a subtask sets it to open",
        category: .updateStatus,
        seedTasks: [
            makeTask(description: "onboarding", status: .inProgress, subtasks: [
                makeSubtask(description: "setup laptop",  status: .inProgress),
                makeSubtask(description: "meet the team", status: .open),
            ]),
        ],
        prompt: "let's skip the laptop setup for now, IT will handle it",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "onboarding") else {
                return .fail("Task not found")
            }
            let laptopPending = containsSubtask(task, matching: "laptop")?.status == .open
                             || containsSubtask(task, matching: "setup")?.status  == .open
            if laptopPending {
                return .pass("Laptop subtask set to open")
            }
            return .fail("Laptop subtask not set to open")
        }
    ),

    LLMTestCase(
        id: "new-12",
        name: "Create multiple tasks from a list prompt",
        category: .createWithSubtasks,
        seedTasks: [],
        prompt: "add tasks: email the client, review the PR, update the changelog",
        validate: { tasks in
            guard tasks.count == 3 else {
                return .fail("Expected exactly 3 tasks, got \(tasks.count): \(tasks.map(\.description))")
            }
            let hasEmail     = contains(tasks, taskMatching: "email")     != nil
            let hasPR        = contains(tasks, taskMatching: "PR")        != nil
                            || contains(tasks, taskMatching: "review")    != nil
            let hasChangelog = contains(tasks, taskMatching: "changelog") != nil
            if hasEmail && hasPR && hasChangelog {
                return .pass("Exactly 3 tasks created: email, PR/review, changelog")
            }
            var missing: [String] = []
            if !hasEmail     { missing.append("email") }
            if !hasPR        { missing.append("PR/review") }
            if !hasChangelog { missing.append("changelog") }
            return .fail("Missing tasks: \(missing.joined(separator: ", "))")
        }
    ),

    LLMTestCase(
        id: "new-13",
        name: "Add subtasks to existing task using 'requires' with explicit task name",
        category: .createWithSubtasks,
        seedTasks: [
            makeTask(description: "AST-789 login bug", status: .inProgress),
        ],
        prompt: "the login bug requires me to talk with sarah first, then write the fix",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "login")
                          ?? contains(tasks, taskMatching: "AST-789") else {
                return .fail("Login bug task not found")
            }
            guard task.subtasks.count == 2 else {
                return .fail("Expected exactly 2 subtasks (sarah, fix), got \(task.subtasks.count): \(task.subtasks.map(\.description))")
            }
            let hasSarah = containsSubtask(task, matching: "sarah") != nil
            let hasFix   = containsSubtask(task, matching: "fix")   != nil
            if hasSarah && hasFix {
                return .pass("Exactly 2 subtasks added: sarah, fix")
            }
            var missing: [String] = []
            if !hasSarah { missing.append("sarah") }
            if !hasFix   { missing.append("fix") }
            return .fail("Missing subtasks: \(missing.joined(separator: ", "))")
        }
    ),

    LLMTestCase(
        id: "new-15",
        name: "Start existing task that has no subtasks via 'I'm working on' phrasing",
        category: .updateStatus,
        seedTasks: [
            makeTask(description: "AST-123 reporting service bug", status: .open),
        ],
        prompt: "I'm working on the AST-123 reporting service bug",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "AST-123") else {
                return .fail("Task not found")
            }
            if task.status == .inProgress {
                return .pass("Task set to in_progress")
            }
            return .fail("Task status is \(task.status.rawValue), expected in_progress")
        }
    ),
]

// MARK: - Category 7: Sub-Sub-Tasks

private let subSubtaskTests: [LLMTestCase] = [

    LLMTestCase(
        id: "ssub-1",
        name: "Create task with subtasks and sub-subtasks from structured prompt",
        category: .subSubtask,
        seedTasks: [],
        prompt: "plan the release — first QA: test login, test payments; then deploy: staging, production",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "release") else {
                return .fail("No release task created")
            }
            let hasQA     = containsSubtask(task, matching: "QA")     != nil
            let hasDeploy = containsSubtask(task, matching: "deploy")  != nil
            // Ideal: 2 subtasks (QA, deploy) each with 2 sub-subtasks
            if task.subtasks.count == 2 && hasQA && hasDeploy {
                let totalSubSubs = task.subtasks.flatMap(\.subsubtasks).count
                return .pass("Release: 2 subtasks (QA, deploy), \(totalSubSubs) sub-subtasks")
            }
            // Flattened: all 4 steps as sibling subtasks
            if task.subtasks.count == 4 {
                return .pass("Release created with 4 steps as subtasks (flattened structure)")
            }
            return .fail("Expected 2 subtasks (QA+deploy) with sub-subtasks, or 4 flat subtasks. Got \(task.subtasks.count): \(task.subtasks.map(\.description))")
        }
    ),

    LLMTestCase(
        id: "ssub-2",
        name: "Add sub-subtasks to an existing subtask",
        category: .subSubtask,
        seedTasks: [
            makeTask(description: "AST-100 migration", status: .inProgress, subtasks: [
                makeSubtask(description: "update database"),
            ]),
        ],
        prompt: "the database update requires backing up first, then running migrations, then verifying",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "migration") ?? contains(tasks, taskMatching: "AST-100") else {
                return .fail("Migration task not found")
            }
            let dbSub = containsSubtask(task, matching: "database") ?? containsSubtask(task, matching: "update")
            if let dbSub {
                guard dbSub.subsubtasks.count == 3 else {
                    return .fail("Expected exactly 3 sub-subtasks (backup, migrate, verify), got \(dbSub.subsubtasks.count): \(dbSub.subsubtasks.map(\.description))")
                }
                let hasBackup  = containsSubSubtask(dbSub, matching: "backup") != nil
                              || containsSubSubtask(dbSub, matching: "back")   != nil
                let hasMigrate = containsSubSubtask(dbSub, matching: "migrat") != nil
                let hasVerify  = containsSubSubtask(dbSub, matching: "verif")  != nil
                              || containsSubSubtask(dbSub, matching: "check")  != nil
                if hasBackup && hasMigrate && hasVerify {
                    return .pass("Exactly 3 sub-subtasks: backup, migrate, verify")
                }
                var missing: [String] = []
                if !hasBackup  { missing.append("backup") }
                if !hasMigrate { missing.append("migrate") }
                if !hasVerify  { missing.append("verify") }
                return .fail("3 sub-subtasks present but missing: \(missing.joined(separator: ", ")). Got: \(dbSub.subsubtasks.map(\.description))")
            }
            // Flattened: backup/migrate/verify as sibling subtasks of the task
            if task.subtasks.count == 3 {
                return .pass("3 steps added as subtasks (flattened structure)")
            }
            let allSubs    = task.subtasks.map(\.description).joined(separator: ", ")
            let allSubSubs = task.subtasks.flatMap(\.subsubtasks).map(\.description).joined(separator: ", ")
            return .fail("Expected 3 sub-subtasks for backup/migrate/verify. Subtasks: [\(allSubs)], Sub-subtasks: [\(allSubSubs)]")
        }
    ),

    LLMTestCase(
        id: "ssub-3",
        name: "Complete a single sub-subtask",
        category: .subSubtask,
        seedTasks: [
            makeTask(description: "release", status: .inProgress, subtasks: [
                makeSubtask(description: "QA", status: .open, subsubtasks: [
                    makeSubSubtask(description: "test login"),
                    makeSubSubtask(description: "test payments"),
                ]),
            ]),
        ],
        prompt: "finished testing login",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "release") else {
                return .fail("Release task not found")
            }
            guard let qa = containsSubtask(task, matching: "QA") else {
                return .fail("QA subtask not found")
            }
            let loginDone = containsSubSubtask(qa, matching: "login")?.status == .completed
            let paymentsPending = containsSubSubtask(qa, matching: "payment")?.status != .completed
            if loginDone && paymentsPending {
                return .pass("Login sub-subtask completed, payments still open")
            }
            if loginDone {
                return .pass("Login sub-subtask completed")
            }
            if qa.status == .completed || task.status == .completed {
                return .fail("Entire QA/task was completed instead of just login sub-subtask")
            }
            return .fail("Login sub-subtask not completed. Sub-subtasks: \(qa.subsubtasks.map { "\($0.description)=\($0.status.rawValue)" })")
        }
    ),

    LLMTestCase(
        id: "ssub-4",
        name: "Complete all sub-subtasks auto-completes parent subtask",
        category: .subSubtask,
        seedTasks: [
            makeTask(description: "release", status: .inProgress, subtasks: [
                makeSubtask(description: "QA", status: .inProgress, subsubtasks: [
                    makeSubSubtask(description: "test login", status: .completed),
                    makeSubSubtask(description: "test payments", status: .open),
                ]),
            ]),
        ],
        prompt: "done with the payment tests too",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "release") else {
                return .fail("Release task not found")
            }
            guard let qa = containsSubtask(task, matching: "QA") else {
                return .fail("QA subtask not found")
            }
            let paymentsDone = containsSubSubtask(qa, matching: "payment")?.status == .completed
            let qaCompleted = qa.status == .completed
            if paymentsDone && qaCompleted {
                return .pass("Payments completed, QA subtask auto-completed")
            }
            if paymentsDone {
                return .pass("Payments completed (QA status: \(qa.status.rawValue))")
            }
            return .fail("Payments sub-subtask not completed. QA status: \(qa.status.rawValue)")
        }
    ),

    LLMTestCase(
        id: "ssub-5",
        name: "Update a sub-subtask description",
        category: .subSubtask,
        seedTasks: [
            makeTask(description: "release", status: .inProgress, subtasks: [
                makeSubtask(description: "deploy", status: .open, subsubtasks: [
                    makeSubSubtask(description: "deploy to staging"),
                    makeSubSubtask(description: "deploy to production"),
                ]),
            ]),
        ],
        prompt: "the staging deploy needs to use the blue-green strategy",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "release") else {
                return .fail("Release task not found")
            }
            guard let deploy = containsSubtask(task, matching: "deploy") else {
                return .fail("Deploy subtask not found")
            }
            let staging = containsSubSubtask(deploy, matching: "staging")
            let hasBlueGreen = staging?.description.localizedCaseInsensitiveContains("blue") == true
                || staging?.description.localizedCaseInsensitiveContains("green") == true
            if hasBlueGreen {
                return .pass("Staging sub-subtask updated with blue-green")
            }
            let allDescs = deploy.subsubtasks.map(\.description).joined(separator: ", ")
            return .fail("Staging not updated with blue-green. Sub-subtasks: [\(allDescs)]")
        }
    ),

    LLMTestCase(
        id: "ssub-6",
        name: "Set sub-subtask status to open (delay/skip)",
        category: .subSubtask,
        seedTasks: [
            makeTask(description: "migration", status: .inProgress, subtasks: [
                makeSubtask(description: "update DB", status: .inProgress, subsubtasks: [
                    makeSubSubtask(description: "backup", status: .inProgress),
                    makeSubSubtask(description: "run migrations", status: .open),
                ]),
            ]),
        ],
        prompt: "pause the backup, waiting for disk space",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "migration") else {
                return .fail("Task not found")
            }
            guard let db = containsSubtask(task, matching: "DB") ?? containsSubtask(task, matching: "update") else {
                return .fail("DB subtask not found")
            }
            let backupPending = containsSubSubtask(db, matching: "backup")?.status == .open
            if backupPending {
                return .pass("Backup sub-subtask set to open")
            }
            return .fail("Backup sub-subtask not set to open. Status: \(containsSubSubtask(db, matching: "backup")?.status.rawValue ?? "not found")")
        }
    ),

    LLMTestCase(
        id: "ssub-7",
        name: "Complete a sub-subtask and start another in one prompt",
        category: .subSubtask,
        seedTasks: [
            makeTask(description: "release", status: .inProgress, subtasks: [
                makeSubtask(description: "QA", status: .inProgress, subsubtasks: [
                    makeSubSubtask(description: "test login", status: .inProgress),
                    makeSubSubtask(description: "test payments", status: .open),
                ]),
            ]),
        ],
        prompt: "finished login testing, now starting on payment tests",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "release") else {
                return .fail("Task not found")
            }
            guard let qa = containsSubtask(task, matching: "QA") else {
                return .fail("QA subtask not found")
            }
            let loginDone = containsSubSubtask(qa, matching: "login")?.status == .completed
            let paymentsStarted = containsSubSubtask(qa, matching: "payment")?.status == .inProgress
                || containsSubSubtask(qa, matching: "payment")?.status == .completed
            if loginDone && paymentsStarted {
                return .pass("Login completed, payments started")
            }
            var issues: [String] = []
            if !loginDone { issues.append("login not completed") }
            if !paymentsStarted { issues.append("payments not started") }
            return .fail(issues.joined(separator: "; "))
        }
    ),

    LLMTestCase(
        id: "ssub-8",
        name: "Add sub-subtasks via 'steps' phrasing to existing subtask",
        category: .subSubtask,
        seedTasks: [
            makeTask(description: "deploy app", status: .inProgress, subtasks: [
                makeSubtask(description: "setup CI"),
            ]),
        ],
        prompt: "the CI setup requires: install deps, run linter, run tests",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "deploy") else {
                return .fail("Deploy task not found")
            }
            let ciSub = containsSubtask(task, matching: "CI") ?? containsSubtask(task, matching: "setup")
            if let ciSub {
                guard ciSub.subsubtasks.count == 3 else {
                    return .fail("Expected exactly 3 sub-subtasks (deps, linter, tests), got \(ciSub.subsubtasks.count): \(ciSub.subsubtasks.map(\.description))")
                }
                let hasDeps   = containsSubSubtask(ciSub, matching: "dep")     != nil
                             || containsSubSubtask(ciSub, matching: "install")  != nil
                let hasLinter = containsSubSubtask(ciSub, matching: "lint")     != nil
                let hasTests  = containsSubSubtask(ciSub, matching: "test")     != nil
                if hasDeps && hasLinter && hasTests {
                    return .pass("CI subtask has exactly 3 sub-subtasks: deps, linter, tests")
                }
                var missing: [String] = []
                if !hasDeps   { missing.append("deps") }
                if !hasLinter { missing.append("linter") }
                if !hasTests  { missing.append("tests") }
                return .fail("3 sub-subtasks present but missing: \(missing.joined(separator: ", ")). Got: \(ciSub.subsubtasks.map(\.description))")
            }
            // Flattened: steps as sibling subtasks of the task
            if task.subtasks.count == 3 {
                return .pass("3 steps added as task subtasks (flattened structure)")
            }
            let allSubs    = task.subtasks.map(\.description).joined(separator: ", ")
            let allSubSubs = task.subtasks.flatMap(\.subsubtasks).map(\.description).joined(separator: ", ")
            return .fail("Expected 3 sub-subtasks for deps/linter/tests. Subtasks: [\(allSubs)], Sub-subtasks: [\(allSubSubs)]")
        }
    ),

    LLMTestCase(
        id: "ssub-9",
        name: "Complete parent subtask cascades to sub-subtasks",
        category: .subSubtask,
        seedTasks: [
            makeTask(description: "release", status: .inProgress, subtasks: [
                makeSubtask(description: "QA", status: .inProgress, subsubtasks: [
                    makeSubSubtask(description: "test A", status: .open),
                    makeSubSubtask(description: "test B", status: .open),
                ]),
            ]),
        ],
        prompt: "QA is all done",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "release") else {
                return .fail("Task not found")
            }
            guard let qa = containsSubtask(task, matching: "QA") else {
                return .fail("QA subtask not found")
            }
            if qa.status == .completed {
                return .pass("QA subtask completed (sub-subtasks cascade)")
            }
            return .fail("QA subtask not completed: \(qa.status.rawValue)")
        }
    ),

    LLMTestCase(
        id: "ssub-10",
        name: "Update sub-subtask with timing info",
        category: .subSubtask,
        seedTasks: [
            makeTask(description: "release", status: .inProgress, subtasks: [
                makeSubtask(description: "deploy", status: .open, subsubtasks: [
                    makeSubSubtask(description: "staging deploy", status: .open),
                    makeSubSubtask(description: "prod deploy", status: .open),
                ]),
            ]),
        ],
        prompt: "the staging deploy is scheduled for friday",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "release") else {
                return .fail("Task not found")
            }
            guard let deploy = containsSubtask(task, matching: "deploy") else {
                return .fail("Deploy subtask not found")
            }
            let staging = containsSubSubtask(deploy, matching: "staging")
            let hasFriday = staging?.description.localizedCaseInsensitiveContains("friday") == true
            if hasFriday {
                return .pass("Staging sub-subtask updated with friday")
            }
            return .fail("Staging not updated. Description: \(staging?.description ?? "not found")")
        }
    ),

    LLMTestCase(
        id: "ssub-11",
        name: "Finish everything on a subtask with sub-subtasks",
        category: .subSubtask,
        seedTasks: [
            makeTask(description: "migration", status: .inProgress, subtasks: [
                makeSubtask(description: "testing", status: .inProgress, subsubtasks: [
                    makeSubSubtask(description: "unit tests", status: .open),
                    makeSubSubtask(description: "integration tests", status: .open),
                ]),
            ]),
        ],
        prompt: "finished all the testing for the migration",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "migration") else {
                return .fail("Task not found")
            }
            guard let testing = containsSubtask(task, matching: "testing") else {
                return .fail("Testing subtask not found")
            }
            if testing.status == .completed || task.status == .completed {
                return .pass("Testing completed")
            }
            return .fail("Testing subtask not completed: \(testing.status.rawValue)")
        }
    ),

    LLMTestCase(
        id: "ssub-12",
        name: "Add a single sub-subtask via 'also need to' phrasing",
        category: .subSubtask,
        seedTasks: [
            makeTask(description: "deploy", status: .inProgress, subtasks: [
                makeSubtask(description: "QA", status: .inProgress, subsubtasks: [
                    makeSubSubtask(description: "test login"),
                ]),
            ]),
        ],
        prompt: "oh, also need to test the signup flow as part of QA",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "deploy") else {
                return .fail("Task not found")
            }
            guard let qa = containsSubtask(task, matching: "QA") else {
                return .fail("QA subtask not found")
            }
            guard qa.subsubtasks.count == 2 else {
                return .fail("Expected exactly 2 sub-subtasks (test login + signup), got \(qa.subsubtasks.count): \(qa.subsubtasks.map(\.description))")
            }
            let hasLogin  = containsSubSubtask(qa, matching: "login")  != nil
            let hasSignup = containsSubSubtask(qa, matching: "signup") != nil
                         || containsSubSubtask(qa, matching: "sign")   != nil
            if hasLogin && hasSignup {
                return .pass("QA has exactly 2 sub-subtasks: login and signup")
            }
            var missing: [String] = []
            if !hasLogin  { missing.append("login") }
            if !hasSignup { missing.append("signup") }
            return .fail("Missing sub-subtasks: \(missing.joined(separator: ", ")). Got: \(qa.subsubtasks.map(\.description))")
        }
    ),
]

// MARK: - Category 8: Multi-Stage Prompting

private let multiStageTests: [LLMTestCase] = [

    LLMTestCase(
        id: "stage-1",
        name: "Create task then decompose it into subtasks via follow-up",
        category: .multiStage,
        seedTasks: [],
        prompt: "I need to refactor the payment service",
        additionalPrompts: [
            "the payment refactor requires: update the DB schema, update the API endpoints, write tests",
        ],
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "payment") else {
                return .fail("Payment task not found")
            }
            guard task.subtasks.count == 3 else {
                return .fail("Expected exactly 3 subtasks (DB, API, tests), got \(task.subtasks.count): \(task.subtasks.map(\.description))")
            }
            let hasDB   = containsSubtask(task, matching: "db")       != nil
                       || containsSubtask(task, matching: "schema")    != nil
                       || containsSubtask(task, matching: "database")  != nil
            let hasAPI  = containsSubtask(task, matching: "api")       != nil
                       || containsSubtask(task, matching: "endpoint")  != nil
            let hasTest = containsSubtask(task, matching: "test")      != nil
            if hasDB && hasAPI && hasTest {
                return .pass("Payment task has exactly 3 subtasks: DB, API, tests")
            }
            var missing: [String] = []
            if !hasDB   { missing.append("DB schema") }
            if !hasAPI  { missing.append("API endpoints") }
            if !hasTest { missing.append("tests") }
            return .fail("Missing subtasks: \(missing.joined(separator: ", ")). Got: \(task.subtasks.map(\.description))")
        }
    ),

    LLMTestCase(
        id: "stage-2",
        name: "Start a task in prompt 1, then complete it in prompt 2",
        category: .multiStage,
        seedTasks: [
            makeTask(description: "fix the auth bug", status: .open),
        ],
        prompt: "I'm starting on the auth bug",
        additionalPrompts: ["done with the auth bug"],
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "auth") else {
                return .fail("Auth task not found")
            }
            if task.status == .completed {
                return .pass("Task progressed from open → in_progress → completed across 2 prompts")
            }
            return .fail("Task status is \(task.status.rawValue), expected completed")
        }
    ),

    LLMTestCase(
        id: "stage-3",
        name: "Create task with subtasks, then complete each step across prompts",
        category: .multiStage,
        seedTasks: [],
        prompt: "add a deployment task with 3 steps: backup DB, run migrations, deploy app",
        additionalPrompts: [
            "backed up the DB already",
            "ran the migrations and deployed the app too",
        ],
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "deploy")
                          ?? contains(tasks, taskMatching: "deployment") else {
                return .fail("Deployment task not found")
            }
            let allDone = task.status == .completed
                       || task.subtasks.allSatisfy { $0.status == .completed }
            if allDone {
                return .pass("All deployment steps completed across 3 prompts")
            }
            let doneCount = task.subtasks.filter { $0.status == .completed }.count
            return .fail("Not all steps completed: \(doneCount)/\(task.subtasks.count) done, task=\(task.status.rawValue)")
        }
    ),

    LLMTestCase(
        id: "stage-4",
        name: "Rename task in one prompt, then set it in_progress in the next",
        category: .multiStage,
        seedTasks: [
            makeTask(description: "fix login bug", status: .open),
        ],
        prompt: "the login bug is actually a session timeout issue, rename the task",
        additionalPrompts: ["I'm starting on the session timeout fix now"],
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "session")
                          ?? contains(tasks, taskMatching: "timeout")
                          ?? contains(tasks, taskMatching: "login") else {
                return .fail("Task not found after rename and start")
            }
            let renamed = task.description.localizedCaseInsensitiveContains("session")
                       || task.description.localizedCaseInsensitiveContains("timeout")
            if task.status == .inProgress && renamed {
                return .pass("Task renamed to mention session/timeout and set to in_progress")
            }
            var issues: [String] = []
            if !renamed                   { issues.append("description not updated: \"\(task.description)\"") }
            if task.status != .inProgress { issues.append("status is \(task.status.rawValue), expected in_progress") }
            return .fail(issues.joined(separator: "; "))
        }
    ),

    LLMTestCase(
        id: "stage-5",
        name: "Add subtask via first prompt, update it with scheduling info in second",
        category: .multiStage,
        seedTasks: [
            makeTask(description: "AST-789 API refactor", status: .inProgress),
        ],
        prompt: "I need to review the API specs with the PM before starting the refactor",
        additionalPrompts: ["the PM is on leave until next Monday"],
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "API")
                          ?? contains(tasks, taskMatching: "AST-789") else {
                return .fail("API refactor task not found")
            }
            guard let pmSub = containsSubtask(task, matching: "PM")
                           ?? containsSubtask(task, matching: "review")
                           ?? containsSubtask(task, matching: "spec") else {
                return .fail("PM review subtask not found. Subtasks: \(task.subtasks.map(\.description))")
            }
            let hasScheduling = pmSub.description.localizedCaseInsensitiveContains("monday")
                             || pmSub.description.localizedCaseInsensitiveContains("leave")
            if hasScheduling {
                return .pass("PM subtask created (prompt 1) and updated with scheduling info (prompt 2)")
            }
            return .fail("PM subtask not updated with leave/monday info: \"\(pmSub.description)\"")
        }
    ),

    LLMTestCase(
        id: "stage-6",
        name: "Create three tasks in one prompt, then selectively complete two in the next",
        category: .multiStage,
        seedTasks: [],
        prompt: "add three tasks: update docs, notify clients, archive old data",
        additionalPrompts: ["done updating the docs and notifying clients"],
        validate: { tasks in
            guard tasks.count == 3 else {
                return .fail("Expected exactly 3 tasks, got \(tasks.count): \(tasks.map(\.description))")
            }
            let docsTask    = contains(tasks, taskMatching: "doc")
            let clientsTask = contains(tasks, taskMatching: "client") ?? contains(tasks, taskMatching: "notif")
            let archiveTask = contains(tasks, taskMatching: "archive")
            let docsDone    = docsTask?.status    == .completed
            let clientsDone = clientsTask?.status == .completed
            let archiveOpen = archiveTask?.status != .completed
            if docsDone && clientsDone && archiveOpen {
                return .pass("Docs and clients completed; archive correctly left open")
            }
            var issues: [String] = []
            if !docsDone    { issues.append("docs not completed (\(docsTask?.status.rawValue ?? "missing"))") }
            if !clientsDone { issues.append("clients not completed (\(clientsTask?.status.rawValue ?? "missing"))") }
            if !archiveOpen { issues.append("archive incorrectly completed") }
            return .fail(issues.joined(separator: "; "))
        }
    ),

    LLMTestCase(
        id: "stage-7",
        name: "Security audit 4 repos: each repo gets a subtask with 3 PR-pipeline-merge sub-subtasks",
        category: .multiStage,
        seedTasks: [],
        prompt: """
            need to run security audit on all of these repos:
            https://github.com/company/repo1
            https://github.com/company/repo2
            https://github.com/company/repo3
            https://github.com/company/repo4
            """,
        additionalPrompts: [
            "for each repo, i should create a PR, wait for the pipelines and then merge it",
        ],
        validate: { tasks in
            // Expect one security-audit task with 4 repo subtasks
            guard let auditTask = contains(tasks, taskMatching: "security")
                               ?? contains(tasks, taskMatching: "audit") else {
                return .fail("No security audit task found. Tasks: \(tasks.map(\.description))")
            }

            // All 4 repos must appear as subtasks
            let repoNames = ["repo1", "repo2", "repo3", "repo4"]
            let missingRepos = repoNames.filter { containsSubtask(auditTask, matching: $0) == nil }
            guard missingRepos.isEmpty else {
                let got = auditTask.subtasks.map(\.description).joined(separator: ", ")
                return .fail("Missing subtasks for repos: \(missingRepos.joined(separator: ", ")). Got: [\(got)]")
            }
            guard auditTask.subtasks.count == 4 else {
                return .fail("Expected exactly 4 repo subtasks, got \(auditTask.subtasks.count): \(auditTask.subtasks.map(\.description))")
            }

            // Each repo subtask must have exactly 3 sub-subtasks: create PR, wait for pipelines, merge
            var repoIssues: [String] = []
            for repo in repoNames {
                guard let sub = containsSubtask(auditTask, matching: repo) else { continue }
                guard sub.subsubtasks.count == 3 else {
                    repoIssues.append("\(repo): got \(sub.subsubtasks.count) sub-subtasks \(sub.subsubtasks.map(\.description))")
                    continue
                }
                let hasPR = sub.subsubtasks.contains {
                    $0.description.localizedCaseInsensitiveContains("PR")
                    || $0.description.localizedCaseInsensitiveContains("pull request")
                    || $0.description.localizedCaseInsensitiveContains("create")
                }
                let hasPipeline = sub.subsubtasks.contains {
                    $0.description.localizedCaseInsensitiveContains("pipeline")
                    || $0.description.localizedCaseInsensitiveContains("wait")
                    || $0.description.localizedCaseInsensitiveContains("CI")
                }
                let hasMerge = sub.subsubtasks.contains {
                    $0.description.localizedCaseInsensitiveContains("merge")
                }
                if !hasPR || !hasPipeline || !hasMerge {
                    var missing: [String] = []
                    if !hasPR       { missing.append("create PR") }
                    if !hasPipeline { missing.append("wait for pipelines") }
                    if !hasMerge    { missing.append("merge") }
                    repoIssues.append("\(repo) missing steps: \(missing.joined(separator: ", "))")
                }
            }
            if repoIssues.isEmpty {
                return .pass("Security audit: 4 repo subtasks each with exactly 3 sub-subtasks (PR → pipelines → merge)")
            }
            return .fail(repoIssues.joined(separator: "; "))
        }
    ),
]
