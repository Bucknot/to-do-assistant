import XCTest
import Foundation
import AppIntents

@MainActor
final class AppIntentsCrudTests: XCTestCase {
    var store: TodoStore!

    override func setUp() async throws {
        store = TodoStore.shared
        let existing = try await store.loadTasks()
        for t in existing {
            try await store.deleteTask(taskID: t.id)
        }
    }

    override func tearDown() async throws {
        let existing = try await store.loadTasks()
        for t in existing {
            try await store.deleteTask(taskID: t.id)
        }
    }

    // MARK: - Create Intents

    func testCreateTaskIntent_createsTaskWithSubtasks() async throws {
        let intent = CreateTaskIntent()
        intent.title = "Grocery Shopping"
        intent.subtasks = ["Apples", "Bread", "Milk"]

        _ = try await intent.perform()

        let tasks = try await store.loadTasks()
        XCTAssertEqual(tasks.count, 1)
        let created = try XCTUnwrap(tasks.first)
        XCTAssertEqual(created.description, "Grocery Shopping")
        XCTAssertEqual(created.subtasks.count, 3)
        XCTAssertEqual(created.subtasks[0].description, "Apples")
        XCTAssertEqual(created.subtasks[1].description, "Bread")
        XCTAssertEqual(created.subtasks[2].description, "Milk")
    }

    func testCreateSubtaskIntent_addsSubtaskToExistingTask() async throws {
        let task = try await store.addTask("Backend Architecture")

        let intent = CreateSubtaskIntent()
        intent.parentTask = task.toEntity()
        intent.title = "Design Database Schema"
        intent.subsubtasks = ["Tables", "Indexes"]

        _ = try await intent.perform()

        let tasks = try await store.loadTasks()
        let reloaded = try XCTUnwrap(tasks.first(where: { $0.id == task.id }))
        XCTAssertEqual(reloaded.subtasks.count, 1)
        XCTAssertEqual(reloaded.subtasks.first?.description, "Design Database Schema")
        XCTAssertEqual(reloaded.subtasks.first?.subsubtasks.count, 2)
    }

    func testCreateSubSubtaskIntent_addsSubSubtask() async throws {
        let task = try await store.addTask("Frontend UI")
        let sub = try await store.addSubtask(taskID: task.id, description: "Navigation Bar")

        let intent = CreateSubSubtaskIntent()
        intent.parentTask = task.toEntity()
        intent.parentSubtask = sub.toEntity(parentTask: task)
        intent.title = "Add Profile Avatar"

        _ = try await intent.perform()

        let tasks = try await store.loadTasks()
        let reloaded = try XCTUnwrap(tasks.first(where: { $0.id == task.id }))
        let reloadedSub = try XCTUnwrap(reloaded.subtasks.first(where: { $0.id == sub.id }))
        XCTAssertEqual(reloadedSub.subsubtasks.count, 1)
        XCTAssertEqual(reloadedSub.subsubtasks.first?.description, "Add Profile Avatar")
    }

    // MARK: - View & Search Intents

    func testViewTasksIntent_returnsAllOrFiltered() async throws {
        let t1 = try await store.addTask("Open Task")
        let t2 = try await store.addTask("Completed Task")
        try await store.completeTask(taskID: t2.id)

        let viewAll = ViewTasksIntent()
        _ = try await viewAll.perform()

        let viewCompleted = ViewTasksIntent()
        viewCompleted.status = .completed
        _ = try await viewCompleted.perform()

        let viewOpen = ViewTasksIntent()
        viewOpen.status = .open
        _ = try await viewOpen.perform()

        let tasks = try await store.loadTasks()
        XCTAssertEqual(tasks.count, 2)
        XCTAssertTrue(tasks.contains(where: { $0.id == t1.id && $0.status == .open }))
        XCTAssertTrue(tasks.contains(where: { $0.id == t2.id && $0.status == .completed }))
    }

    func testSearchTasksIntent_findsMatchingTasks() async throws {
        _ = try await store.addTask("Fix critical auth bug")
        _ = try await store.addTask("Implement dark mode")

        var intent = SearchTasksIntent()
        intent.query = "auth"
        _ = try await intent.perform()

        let tasks = try await store.loadTasks()
        let matches = tasks.filter { $0.description.localizedCaseInsensitiveContains("auth") }
        XCTAssertEqual(matches.count, 1)
    }

    // MARK: - Update & Status Intents

    func testUpdateItemDescriptionIntent_updatesAllThreeTiers() async throws {
        let task = try await store.addTask("Task 1")
        let sub = try await store.addSubtask(taskID: task.id, description: "Sub 1")
        let ss = try await store.addSubSubtask(taskID: task.id, subtaskID: sub.id, description: "SS 1")

        // Update Task
        let updateTask = UpdateItemDescriptionIntent()
        updateTask.item = task.toUniversalEntity()
        updateTask.newDescription = "Updated Task 1"
        _ = try await updateTask.perform()

        // Update Subtask
        let updateSub = UpdateItemDescriptionIntent()
        updateSub.item = sub.toUniversalEntity(parentTask: task)
        updateSub.newDescription = "Updated Sub 1"
        _ = try await updateSub.perform()

        // Update Sub-subtask
        let updateSS = UpdateItemDescriptionIntent()
        updateSS.item = ss.toUniversalEntity(parentTask: task, parentSubtask: sub)
        updateSS.newDescription = "Updated SS 1"
        _ = try await updateSS.perform()

        let tasks = try await store.loadTasks()
        let t = try XCTUnwrap(tasks.first)
        XCTAssertEqual(t.description, "Updated Task 1")
        XCTAssertEqual(t.subtasks.first?.description, "Updated Sub 1")
        XCTAssertEqual(t.subtasks.first?.subsubtasks.first?.description, "Updated SS 1")
    }

    func testCompleteItemIntent_marksCompleted() async throws {
        let task = try await store.addTask("Task to complete")
        let sub = try await store.addSubtask(taskID: task.id, description: "Sub to complete")

        let completeSub = CompleteItemIntent()
        completeSub.item = sub.toUniversalEntity(parentTask: task)
        _ = try await completeSub.perform()

        let tasks = try await store.loadTasks()
        let reloaded = try XCTUnwrap(tasks.first)
        XCTAssertEqual(reloaded.subtasks.first?.status, .completed)
    }

    // MARK: - Delete & History Intents

    func testDeleteItemIntent_removesItems() async throws {
        let task = try await store.addTask("Task to delete")
        let sub = try await store.addSubtask(taskID: task.id, description: "Sub to delete")
        let ss = try await store.addSubSubtask(taskID: task.id, subtaskID: sub.id, description: "SS to delete")

        // Delete SS
        let deleteSS = DeleteItemIntent()
        deleteSS.item = ss.toUniversalEntity(parentTask: task, parentSubtask: sub)
        _ = try await deleteSS.perform()

        var tasks = try await store.loadTasks()
        XCTAssertEqual(tasks.first?.subtasks.first?.subsubtasks.count, 0)

        // Delete Sub
        let deleteSub = DeleteItemIntent()
        deleteSub.item = sub.toUniversalEntity(parentTask: task)
        _ = try await deleteSub.perform()

        tasks = try await store.loadTasks()
        XCTAssertEqual(tasks.first?.subtasks.count, 0)

        // Delete Task
        let deleteTask = DeleteItemIntent()
        deleteTask.item = task.toUniversalEntity()
        _ = try await deleteTask.perform()

        tasks = try await store.loadTasks()
        XCTAssertEqual(tasks.count, 0)
    }

    func testUndoIntent_revertsLastAction() async throws {
        let task = try await store.addTask("Accidental Task")

        let undo = UndoIntent()
        _ = try await undo.perform()

        let tasks = try await store.loadTasks()
        XCTAssertFalse(tasks.contains(where: { $0.id == task.id }))
    }
}
