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
}
