import XCTest
import Foundation

/// Tests for ToolExecutor.execute() — pure dispatch logic, no LLM required.
@MainActor
final class ToolExecutorTests: XCTestCase {
    var store: TodoStore!
    var vm: TodoStoreViewModel!
    var executor: ToolExecutor!
    var tempDir: URL!

    override func setUp() async throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ToolExecutorTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        store = TodoStore(fileURL: tempDir.appendingPathComponent("todos.json"))
        vm = TodoStoreViewModel(store: store)
        executor = ToolExecutor(storeVM: vm)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    // MARK: - addTask

    func testAddTask_withDescription_createsTask() async throws {
        let result = try await executor.execute(
            name: "addTask",
            arguments: ["taskDescription": "Buy groceries"]
        )
        XCTAssertTrue(result.contains("Buy groceries"), "Result should mention the task name: \(result)")
        let tasks = try await store.loadTasks()
        XCTAssertEqual(tasks.count, 1)
        XCTAssertEqual(tasks.first?.description, "Buy groceries")
        XCTAssertEqual(tasks.first?.status, .open)
    }

    func testAddTask_withSubtasksArray_createsTaskAndSubtasks() async throws {
        let result = try await executor.execute(
            name: "addTask",
            arguments: [
                "taskDescription": "Build feature",
                "subtasks": ["Design", "Implement", "Test"]
            ] as [String: Any]
        )
        XCTAssertTrue(result.contains("3"), "Result should mention subtask count: \(result)")
        let tasks = try await store.loadTasks()
        XCTAssertEqual(tasks.first?.subtasks.count, 3)
    }

    // MARK: - completeSubtask

    func testCompleteSubtask_marksSubtaskCompleted() async throws {
        let task = try await store.addTask("Task")
        let sub = try await store.addSubtask(taskID: task.id, description: "Subtask")

        let result = try await executor.execute(
            name: "completeSubtask",
            arguments: ["taskID": task.id, "subtaskID": sub.id]
        )
        XCTAssertTrue(result.lowercased().contains("complet"), "Result: \(result)")

        let tasks = try await store.loadTasks()
        let subtask = tasks.first?.subtasks.first(where: { $0.id == sub.id })
        XCTAssertEqual(subtask?.status, .completed)
    }

    // MARK: - updateItem

    func testUpdateItem_updatesTaskDescription() async throws {
        let task = try await store.addTask("Old description")

        let result = try await executor.execute(
            name: "updateItem",
            arguments: ["taskID": task.id, "newDescription": "New description"]
        )
        XCTAssertTrue(result.lowercased().contains("updat"), "Result: \(result)")

        let tasks = try await store.loadTasks()
        XCTAssertEqual(tasks.first?.description, "New description")
    }

    // MARK: - setStatus

    func testSetStatus_setsInProgress() async throws {
        let task = try await store.addTask("Status task")

        let result = try await executor.execute(
            name: "setStatus",
            arguments: ["taskID": task.id, "status": "in_progress"]
        )
        XCTAssertTrue(result.lowercased().contains("status"), "Result: \(result)")

        let tasks = try await store.loadTasks()
        XCTAssertEqual(tasks.first?.status, .inProgress)
    }

    func testSetStatus_setsCompleted() async throws {
        let task = try await store.addTask("Status task")

        let result = try await executor.execute(
            name: "setStatus",
            arguments: ["taskID": task.id, "status": "completed"]
        )
        XCTAssertTrue(result.lowercased().contains("status") || result.lowercased().contains("complet"),
                      "Result: \(result)")

        let tasks = try await store.loadTasks()
        XCTAssertEqual(tasks.first?.status, .completed)
    }

    // MARK: - unknown tool

    func testUnknownTool_returnsErrorString_notThrow() async throws {
        let result = try await executor.execute(
            name: "nonExistentTool",
            arguments: [:]
        )
        XCTAssertTrue(result.lowercased().contains("unknown"), "Expected 'unknown' in result: \(result)")
    }
}
