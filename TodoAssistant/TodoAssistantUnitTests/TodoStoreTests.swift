import XCTest
import Foundation

final class TodoStoreTests: XCTestCase {
    var store: TodoStore!
    var tempDir: URL!

    override func setUp() async throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TodoStoreTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        store = TodoStore(fileURL: tempDir.appendingPathComponent("todos.json"))
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    // MARK: - addTask

    func testAddTask_createsTaskWithCorrectDescription() async throws {
        let task = try await store.addTask("Write unit tests")
        XCTAssertEqual(task.description, "Write unit tests")
        XCTAssertEqual(task.status, .open)
        XCTAssertEqual(task.subtasks.count, 0)
    }

    func testAddTask_firstTaskHasValidUUID() async throws {
        let task = try await store.addTask("First task")
        XCTAssertNotEqual(task.id, UUID(uuidString: "00000000-0000-0000-0000-000000000000")!)
    }

    func testAddTask_idsAreUnique() async throws {
        let task1 = try await store.addTask("First task")
        let task2 = try await store.addTask("Second task")
        XCTAssertNotEqual(task1.id, task2.id)
    }

    // MARK: - addSubtask

    func testAddSubtask_addsSubtaskToParent() async throws {
        let task = try await store.addTask("Parent task")
        let sub = try await store.addSubtask(taskID: task.id, description: "Sub item")
        XCTAssertEqual(sub.description, "Sub item")
        XCTAssertEqual(sub.status, .open)
        let tasks = try await store.loadTasks()
        let parent = try XCTUnwrap(tasks.first(where: { $0.id == task.id }))
        XCTAssertEqual(parent.subtasks.count, 1)
    }

    func testAddSubtask_parentTransitionsToInProgress() async throws {
        let task = try await store.addTask("Parent task")
        _ = try await store.addSubtask(taskID: task.id, description: "Sub item")
        let tasks = try await store.loadTasks()
        let parent = try XCTUnwrap(tasks.first(where: { $0.id == task.id }))
        XCTAssertEqual(parent.status, .inProgress)
    }

    // MARK: - completeSubtask

    func testCompleteSubtask_marksSubtaskCompleted() async throws {
        let task = try await store.addTask("Parent task")
        let sub1 = try await store.addSubtask(taskID: task.id, description: "Sub 1")
        _ = try await store.addSubtask(taskID: task.id, description: "Sub 2")
        _ = try await store.completeSubtask(taskID: task.id, subtaskID: sub1.id)
        let tasks = try await store.loadTasks()
        let parent = try XCTUnwrap(tasks.first(where: { $0.id == task.id }))
        XCTAssertEqual(parent.subtasks.first(where: { $0.id == sub1.id })?.status, .completed)
    }

    func testCompleteSubtask_allDone_parentAutoCompletes() async throws {
        let task = try await store.addTask("Parent task")
        let sub = try await store.addSubtask(taskID: task.id, description: "Only subtask")
        let allDone = try await store.completeSubtask(taskID: task.id, subtaskID: sub.id)
        XCTAssertTrue(allDone)
        let tasks = try await store.loadTasks()
        let parent = try XCTUnwrap(tasks.first(where: { $0.id == task.id }))
        XCTAssertEqual(parent.status, .completed)
    }

    func testCompleteSubtask_notAllDone_returnsAndParentNotCompleted() async throws {
        let task = try await store.addTask("Parent task")
        let sub1 = try await store.addSubtask(taskID: task.id, description: "Sub 1")
        _ = try await store.addSubtask(taskID: task.id, description: "Sub 2")
        let allDone = try await store.completeSubtask(taskID: task.id, subtaskID: sub1.id)
        XCTAssertFalse(allDone)
        let tasks = try await store.loadTasks()
        let parent = try XCTUnwrap(tasks.first(where: { $0.id == task.id }))
        XCTAssertNotEqual(parent.status, .completed)
    }

    // MARK: - completeTask

    func testCompleteTask_marksTaskCompleted() async throws {
        let task = try await store.addTask("Full task")
        try await store.completeTask(taskID: task.id)
        let tasks = try await store.loadTasks()
        let done = try XCTUnwrap(tasks.first(where: { $0.id == task.id }))
        XCTAssertEqual(done.status, .completed)
    }

    func testCompleteTask_marksAllSubtasksCompleted() async throws {
        let task = try await store.addTask("Full task")
        _ = try await store.addSubtask(taskID: task.id, description: "Sub A")
        _ = try await store.addSubtask(taskID: task.id, description: "Sub B")
        try await store.completeTask(taskID: task.id)
        let tasks = try await store.loadTasks()
        let done = try XCTUnwrap(tasks.first(where: { $0.id == task.id }))
        XCTAssertTrue(done.subtasks.allSatisfy { $0.status == .completed })
    }

    // MARK: - setTaskStatus

    func testSetTaskStatus_completed_savesSubtaskSnapshot() async throws {
        let task = try await store.addTask("Snapshot task")
        _ = try await store.addSubtask(taskID: task.id, description: "Sub A")
        try await store.setTaskStatus(taskID: task.id, status: .completed)
        let tasks = try await store.loadTasks()
        let t = try XCTUnwrap(tasks.first(where: { $0.id == task.id }))
        XCTAssertEqual(t.status, .completed)
        XCTAssertNotNil(t.subtaskSnapshot)
    }

    func testSetTaskStatus_open_restoresSubtaskStatuses() async throws {
        let task = try await store.addTask("Restore task")
        let sub = try await store.addSubtask(taskID: task.id, description: "Sub A")
        // Force-complete via setTaskStatus
        try await store.setTaskStatus(taskID: task.id, status: .completed)
        // Reopen — should restore subtask to its pre-completion state
        try await store.setTaskStatus(taskID: task.id, status: .open)
        let tasks = try await store.loadTasks()
        let t = try XCTUnwrap(tasks.first(where: { $0.id == task.id }))
        XCTAssertEqual(t.status, .open)
        XCTAssertNil(t.subtaskSnapshot)
        let restored = try XCTUnwrap(t.subtasks.first(where: { $0.id == sub.id }))
        // Subtask was open before completion; it should be restored to open
        XCTAssertNotEqual(restored.status, .completed)
    }

    // MARK: - deleteTask

    func testDeleteTask_removesTask() async throws {
        let task = try await store.addTask("Task to delete")
        try await store.deleteTask(taskID: task.id)
        let tasks = try await store.loadTasks()
        XCTAssertNil(tasks.first(where: { $0.id == task.id }))
    }

    func testDeleteTask_persistsAfterReload() async throws {
        let task = try await store.addTask("Task to delete")
        try await store.deleteTask(taskID: task.id)
        // Create a fresh store pointing to the same file to bypass cache
        let freshStore = TodoStore(fileURL: tempDir.appendingPathComponent("todos.json"))
        let tasks = try await freshStore.loadTasks()
        XCTAssertNil(tasks.first(where: { $0.id == task.id }))
    }

    // MARK: - loadTasks

    func testLoadTasks_emptyJSONArray_returnsEmpty() async throws {
        try "[]".write(to: tempDir.appendingPathComponent("todos.json"),
                       atomically: true, encoding: .utf8)
        let tasks = try await store.loadTasks()
        XCTAssertEqual(tasks.count, 0)
    }

    func testLoadTasks_missingFile_returnsEmpty() async throws {
        // No todos.json written; store should return empty array
        let tasks = try await store.loadTasks()
        XCTAssertEqual(tasks.count, 0)
    }

    func testAddSubtask_toCompletedTask_movesTaskToInProgress() async throws {
        let task = try await store.addTask("KEDA rollout")
        let sub1 = try await store.addSubtask(taskID: task.id, description: "merge PR #1")
        let sub2 = try await store.addSubtask(taskID: task.id, description: "merge PR #2")
        try await store.completeSubtask(taskID: task.id, subtaskID: sub1.id)
        try await store.completeSubtask(taskID: task.id, subtaskID: sub2.id)
        let afterComplete = try await store.loadTasks()
        XCTAssertEqual(afterComplete.first?.status, .completed, "all subtasks done → task auto-completed")

        try await store.addSubtask(taskID: task.id, description: "wait for perf tests")
        let afterAdd = try await store.loadTasks()
        XCTAssertEqual(afterAdd.first?.status, .inProgress,
                       "adding open subtask to completed task must reactivate it")
    }

    func testAddSubSubtask_toCompletedTask_movesParentsToInProgress() async throws {
        let task = try await store.addTask("deploy")
        let sub = try await store.addSubtask(taskID: task.id, description: "run tests")
        try await store.setTaskStatus(taskID: task.id, status: .completed)
        try await store.addSubSubtask(taskID: task.id, subtaskID: sub.id, description: "add coverage check")
        let afterAdd = try await store.loadTasks()
        XCTAssertEqual(afterAdd.first?.status, .inProgress,
                       "adding sub-subtask to completed task must reactivate it")
        XCTAssertEqual(afterAdd.first?.subtasks.first?.status, .inProgress,
                       "parent subtask must also be reactivated")
    }
}
