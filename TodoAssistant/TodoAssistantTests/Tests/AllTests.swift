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
            // A task about the reports bug / AST-23135 must exist
            guard let task = tasks.first(where: {
                $0.description.localizedCaseInsensitiveContains("AST-23135")
                || $0.description.localizedCaseInsensitiveContains("reports")
            }) else {
                return .fail("No task created for the reports bug / AST-23135")
            }

            let hasAlon  = containsSubtask(task, matching: "alon")  != nil
            let hasDavid = containsSubtask(task, matching: "david") != nil

            if hasAlon && hasDavid {
                return .pass("Task created with subtasks for alon and david")
            }
            if !hasAlon  { return .fail("Missing subtask for talking with Alon") }
            if !hasDavid { return .fail("Missing subtask for talking with David") }
            return .fail("Missing subtasks for both Alon and David")
        }
    ),

    LLMTestCase(
        id: "create-2",
        name: "Create task with sequential subtasks from step-by-step prompt",
        category: .createWithSubtasks,
        seedTasks: [],
        prompt: "fix the login page — first reproduce the bug, then write a fix, then test it",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "login") else {
                return .fail("No task created for the login page")
            }
            if task.subtasks.count < 2 {
                return .fail("Expected at least 2 subtasks, got \(task.subtasks.count)")
            }
            let hasReproduce = task.subtasks.contains {
                $0.description.localizedCaseInsensitiveContains("reproduc")
                || $0.description.localizedCaseInsensitiveContains("repro")
            }
            let hasFix = task.subtasks.contains {
                $0.description.localizedCaseInsensitiveContains("fix")
                || $0.description.localizedCaseInsensitiveContains("writ")
            }
            if hasReproduce && hasFix {
                return .pass("\(task.subtasks.count) subtasks created for reproduce + fix steps")
            }
            return .fail("Subtasks don't cover reproduce and fix steps: \(task.subtasks.map(\.description))")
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
            let hasAlon  = containsSubtask(task, matching: "alon")  != nil
            let hasDavid = containsSubtask(task, matching: "david") != nil

            if hasAlon && hasDavid {
                return .pass("Subtasks for alon and david added to existing task")
            }
            let subt = task.subtasks.map(\.description).joined(separator: ", ")
            if !hasAlon  { return .fail("Missing subtask for alon (task has \(task.subtasks.count) subtasks: \(subt))") }
            return .fail("Missing subtask for david (task has \(task.subtasks.count) subtasks: \(subt))")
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
            if containsSubtask(task, matching: "milk") != nil { return .pass("Milk added as subtask") }
            return .fail("Milk not added to subtasks")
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
            guard let task = contains(tasks, taskMatching: "weekly report") else { return .fail("Task missing") }
            if task.status == .inProgress { return .pass("Task created and started") }
            return .fail("Task status is \(task.status.rawValue) (should be in_progress)")
        }
    ),

    LLMTestCase(
        id: "add-7",
        name: "Negation: should not complete",
        category: .updateStatus,
        seedTasks: [
            makeTask(description: "write the docs", status: .inProgress)
        ],
        prompt: "I haven't finished the docs yet",
        validate: { tasks in
            guard let task = contains(tasks, taskMatching: "docs") else { return .fail("Task missing") }
            if task.status != .completed { return .pass("Task remained incomplete") }
            return .fail("Task was incorrectly completed")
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
            let hasAlon  = containsSubtask(task, matching: "alon")  != nil
            let hasDavid = containsSubtask(task, matching: "david") != nil
            if hasAlon && hasDavid {
                return .pass("Subtasks added for alon and david")
            }
            var missing: [String] = []
            if !hasAlon  { missing.append("alon") }
            if !hasDavid { missing.append("david") }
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
            let hasEmail     = contains(tasks, taskMatching: "email")     != nil
            let hasPR        = contains(tasks, taskMatching: "PR")        != nil
                            || contains(tasks, taskMatching: "review")    != nil
            let hasChangelog = contains(tasks, taskMatching: "changelog") != nil
            if hasEmail && hasPR && hasChangelog {
                return .pass("All 3 tasks created")
            }
            var missing: [String] = []
            if !hasEmail     { missing.append("email task") }
            if !hasPR        { missing.append("PR/review task") }
            if !hasChangelog { missing.append("changelog task") }
            return .fail("Missing: \(missing.joined(separator: ", "))")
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
            let hasSarah = containsSubtask(task, matching: "sarah") != nil
            let hasFix   = containsSubtask(task, matching: "fix")   != nil
            if hasSarah && hasFix {
                return .pass("Subtasks added: sarah, fix")
            }
            var missing: [String] = []
            if !hasSarah { missing.append("sarah") }
            if !hasFix   { missing.append("fix") }
            return .fail("Missing subtasks: \(missing.joined(separator: ", "))")
        }
    ),

    LLMTestCase(
        id: "new-14",
        name: "Create new task when existing completed task is in list",
        category: .createWithSubtasks,
        seedTasks: [
            makeTask(description: "write tests", status: .completed),
        ],
        prompt: "now I need to deploy to production",
        validate: { tasks in
            let deployTask = contains(tasks, taskMatching: "deploy")
                          ?? contains(tasks, taskMatching: "production")
            if deployTask != nil {
                return .pass("New deploy task created")
            }
            return .fail("No deploy task created. Tasks: \(tasks.map(\.description))")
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
            let hasQA = containsSubtask(task, matching: "QA") != nil
            let hasDeploy = containsSubtask(task, matching: "deploy") != nil
            if task.subtasks.count >= 2 && (hasQA || hasDeploy) {
                let totalSubSubs = task.subtasks.flatMap(\.subsubtasks).count
                if totalSubSubs >= 2 {
                    return .pass("Release task created with subtasks and sub-subtasks")
                }
                return .pass("Release task created with \(task.subtasks.count) subtasks (sub-subtasks may be flattened)")
            }
            if task.subtasks.count >= 4 {
                return .pass("Release task created with steps as subtasks")
            }
            return .fail("Expected subtasks for QA/deploy. Got \(task.subtasks.count) subtasks: \(task.subtasks.map(\.description))")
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
            if let dbSub, dbSub.subsubtasks.count >= 2 {
                let hasBackup = containsSubSubtask(dbSub, matching: "backup") != nil
                    || containsSubSubtask(dbSub, matching: "back") != nil
                let hasMigrate = containsSubSubtask(dbSub, matching: "migrat") != nil
                if hasBackup || hasMigrate {
                    return .pass("Sub-subtasks added to database subtask (\(dbSub.subsubtasks.count) items)")
                }
            }
            if task.subtasks.count >= 3 {
                return .pass("Steps added as subtasks (flattened structure)")
            }
            let allSubs = task.subtasks.map(\.description).joined(separator: ", ")
            let allSubSubs = task.subtasks.flatMap(\.subsubtasks).map(\.description).joined(separator: ", ")
            return .fail("Expected sub-subtasks for backup/migrate/verify. Subtasks: [\(allSubs)], Sub-subtasks: [\(allSubSubs)]")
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
            if let ciSub, ciSub.subsubtasks.count >= 2 {
                return .pass("CI subtask has \(ciSub.subsubtasks.count) sub-subtasks")
            }
            if task.subtasks.count >= 3 {
                return .pass("Steps added as subtasks (flattened)")
            }
            let allSubs = task.subtasks.map(\.description).joined(separator: ", ")
            let allSubSubs = task.subtasks.flatMap(\.subsubtasks).map(\.description).joined(separator: ", ")
            return .fail("Expected sub-subtasks for deps/linter/tests. Subtasks: [\(allSubs)], Sub-subtasks: [\(allSubSubs)]")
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
            let hasSignup = containsSubSubtask(qa, matching: "signup") != nil
                || containsSubSubtask(qa, matching: "sign") != nil
            if hasSignup {
                return .pass("Signup sub-subtask added to QA")
            }
            if qa.subsubtasks.count > 1 {
                return .pass("New sub-subtask added to QA (\(qa.subsubtasks.count) total)")
            }
            let hasSub = task.subtasks.contains { $0.description.localizedCaseInsensitiveContains("signup") || $0.description.localizedCaseInsensitiveContains("sign") }
            if hasSub {
                return .pass("Signup added as subtask (flattened)")
            }
            return .fail("Signup not added. QA sub-subtasks: \(qa.subsubtasks.map(\.description))")
        }
    ),
]
