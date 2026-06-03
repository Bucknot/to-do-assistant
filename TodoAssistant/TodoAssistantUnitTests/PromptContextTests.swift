import XCTest
import Foundation

final class PromptContextTests: XCTestCase {

    private func task(_ desc: String, _ status: TaskStatus = .open, subs: [Subtask] = []) -> TodoTask {
        TodoTask(id: UUID(), description: desc, status: status, subtasks: subs, createdAt: Date())
    }
    private func sub(_ desc: String, _ status: TaskStatus = .open, subsubtasks: [SubSubtask] = []) -> Subtask {
        Subtask(id: UUID(), description: desc, status: status, subsubtasks: subsubtasks, createdAt: Date())
    }
    private func subsub(_ desc: String, _ status: TaskStatus = .open) -> SubSubtask {
        SubSubtask(id: UUID(), description: desc, status: status, createdAt: Date())
    }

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

    func testContext_completedTasksAreHiddenWithCount() {
        let tasks = [task("write spec"), task("done thing", .completed), task("old thing", .completed)]
        let ctx = PromptContext.contextForPrompt(userPrompt: "unrelated words", tasks: tasks)
        XCTAssertTrue(ctx.contains("write spec"))
        XCTAssertFalse(ctx.contains("done thing"))
        XCTAssertTrue(ctx.contains("+2 completed"))
    }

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

    func testContext_capsExpandedTasksToMax() {
        let tasks = (0..<12).map { task("report number \($0)", subs: [sub("detail \($0)")]) }
        let ctx = PromptContext.contextForPrompt(userPrompt: "report", tasks: tasks)
        let expandedCount = (0..<12).filter { ctx.contains("detail \($0)") }.count
        XCTAssertLessThanOrEqual(expandedCount, 8, "no more than maxExpanded subtrees rendered")
        XCTAssertGreaterThan(expandedCount, 0)
    }

    func testKeywords_dropsStopwordsAndShortTokens() {
        let kw = PromptContext.keywords(from: "I am on the qa")
        XCTAssertTrue(kw.contains("qa"))
        XCTAssertFalse(kw.contains("the"))
        XCTAssertFalse(kw.contains("on"))
        XCTAssertFalse(kw.contains("am"))
    }

    func testContext_includesEightCharTaskID() {
        let t = task("buy milk")
        let ctx = PromptContext.contextForPrompt(userPrompt: "groceries", tasks: [t])
        let shortID = String(t.id.uuidString.prefix(8))
        XCTAssertTrue(ctx.contains("taskID=\(shortID)"), "context: \(ctx)")
    }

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

    func testContext_inProgressTask_alwaysExpandedEvenWithUnrelatedKeywords() {
        let t = task("AST-15436 PR work", .inProgress, subs: [sub("create PR"), sub("review PR"), sub("merge PR")])
        let ctx = PromptContext.contextForPrompt(userPrompt: "all task is done", tasks: [t])
        XCTAssertTrue(ctx.contains("create PR"), "in-progress subtasks must be visible for completeSubtask calls: \(ctx)")
        XCTAssertTrue(ctx.contains("review PR"))
        XCTAssertTrue(ctx.contains("merge PR"))
    }

    func testContext_inProgressTask_expandedEvenWhenKeywordsEmpty() {
        let t = task("review PR #99", .inProgress, subs: [sub("open PR"), sub("merge PR")])
        let ctx = PromptContext.contextForPrompt(userPrompt: "done", tasks: [t])
        XCTAssertTrue(ctx.contains("open PR"), "in-progress task must expand on generic 'done': \(ctx)")
    }

    // MARK: - searchTasksContext

    func testSearchTasks_emptyQuery_returnsNil() {
        let tasks = [task("AST-15436 create PR")]
        XCTAssertNil(PromptContext.searchTasksContext(query: "", tasks: tasks))
    }

    func testSearchTasks_matchingKeyword_returnsOnlyMatchingTask() {
        let t1 = task("AST-15436 create and review PR", subs: [sub("create PR"), sub("review PR")])
        let t2 = task("unrelated standup meeting")
        let result = PromptContext.searchTasksContext(query: "AST-15436", tasks: [t1, t2])!
        XCTAssertTrue(result.contains("AST-15436"))
        XCTAssertFalse(result.contains("standup"))
    }

    func testSearchTasks_matchingKeyword_expandsSubtasks() {
        let t = task("AST-99 fix login", subs: [sub("write fix"), sub("add tests")])
        let result = PromptContext.searchTasksContext(query: "AST-99 fix", tasks: [t])!
        XCTAssertTrue(result.contains("write fix"))
        XCTAssertTrue(result.contains("add tests"))
    }

    func testSearchTasks_noMatches_returnsNoMatchMessage() {
        let tasks = [task("unrelated work")]
        let result = PromptContext.searchTasksContext(query: "AST-99999", tasks: tasks)!
        XCTAssertTrue(result.contains("No tasks matched"))
        XCTAssertTrue(result.contains("AST-99999"))
    }

    func testSearchTasks_completedTasksExcluded() {
        let t1 = task("AST-123 done task", .completed)
        let t2 = task("AST-123 active task")
        let result = PromptContext.searchTasksContext(query: "AST-123", tasks: [t1, t2])!
        XCTAssertTrue(result.contains("active task"))
        XCTAssertFalse(result.contains("done task"))
    }

    func testSearchTasks_capsAtMaxResults() {
        let tasks = (0..<12).map { task("report AST-1 number \($0)", subs: [sub("detail \($0)")]) }
        let result = PromptContext.searchTasksContext(query: "AST-1 report", tasks: tasks, maxResults: 5)!
        let expandedCount = (0..<12).filter { result.contains("detail \($0)") }.count
        XCTAssertLessThanOrEqual(expandedCount, 5)
    }

    func testSystemPrompt_staticRules_mentionsSearchTasks() {
        XCTAssertTrue(SystemPrompt.staticRules.contains("searchTasks"),
                      "static rules must guide model to use searchTasks, not getStatus")
        XCTAssertFalse(SystemPrompt.staticRules.contains("call getStatus to list everything"),
                       "old getStatus fallback guidance must be removed")
    }

    func testSystemPrompt_staticRules_discouragesPostMutationReads() {
        XCTAssertTrue(SystemPrompt.staticRules.contains("Do NOT call getStatus"),
                      "rules must discourage calling getStatus after mutations")
    }
}
