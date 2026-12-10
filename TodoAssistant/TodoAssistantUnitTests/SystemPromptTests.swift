import XCTest

final class SystemPromptTests: XCTestCase {

    func testStripIDs_removesTrailingWithTaskID() {
        XCTAssertEqual(
            SystemPrompt.stripInternalIDs(#"✅ Task "prepare the Q3 offsite" has been created with taskID 0F3024BD."#),
            #"✅ Task "prepare the Q3 offsite" has been created."#)
    }

    func testStripIDs_removesParenthesizedIDs() {
        XCTAssertEqual(
            SystemPrompt.stripInternalIDs(#"✅ Task "test the deployment" created (taskID: BAF7AAF7)."#),
            #"✅ Task "test the deployment" created."#)
        XCTAssertEqual(
            SystemPrompt.stripInternalIDs("✅ Added under Gary (subtaskID=AA1DE181, taskID=BAF7AAF7)."),
            "✅ Added under Gary.")
    }

    func testStripIDs_leavesNormalTextAlone() {
        let text = "✅ Added PR 12345678 review and build #4821 to the task."
        XCTAssertEqual(SystemPrompt.stripInternalIDs(text), text)
    }

    func testRulesMentionSubSubtaskTool() {
        XCTAssertTrue(SystemPrompt.staticRules.contains("addSubSubtask"))
        XCTAssertTrue(SystemPrompt.staticRules.contains("PICK THE RIGHT LEVEL"))
    }
}

final class ToolExecutorTextTests: XCTestCase {
    func testSameText_ignoresCaseSpacingAndTrailingPunctuation() {
        XCTAssertTrue(ToolExecutor.sameText("Talk with John", "talk with john"))
        XCTAssertTrue(ToolExecutor.sameText("  talk  with John. ", "Talk with John"))
        XCTAssertFalse(ToolExecutor.sameText("talk with John", "talk with Johnny"))
        XCTAssertFalse(ToolExecutor.sameText("", ""))
    }

    func testStringList_acceptsMixedArraysAndDropsBlanks() {
        XCTAssertEqual(ToolExecutor.stringList(["a", " b ", ""]), ["a", "b"])
        XCTAssertEqual(ToolExecutor.stringList(["a", 3, "c"] as [Any]), ["a", "c"])
        XCTAssertEqual(ToolExecutor.stringList(nil), [])
    }
}
