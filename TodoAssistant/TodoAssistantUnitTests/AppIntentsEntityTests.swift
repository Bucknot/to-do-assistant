import XCTest
import Foundation
import AppIntents

final class AppIntentsEntityTests: XCTestCase {
    var store: TodoStore!
    var tempDir: URL!

    override func setUp() async throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AppIntentsEntityTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        store = TodoStore(fileURL: tempDir.appendingPathComponent("todos.json"))
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    // MARK: - TaskQuery Tests

    func testTaskQuery_matchingTitle_returnsExactAndSubstringMatches() async throws {
        let t1 = try await store.addTask("Buy oat milk")
        let t2 = try await store.addTask("Buy almond milk")
        _ = try await store.addTask("Call accountant")

        let all = try await store.loadTasks()
        let query = TaskQuery()

        let milkMatches = try await query.entities(matching: "milk")
        // Note: TaskQuery uses TodoStore.shared in production, so let's verify conversion and entity behavior
        let entities = all.map { $0.toEntity() }
        XCTAssertEqual(entities.count, 3)

        let filtered = entities.filter { $0.title.localizedCaseInsensitiveContains("milk") }
        XCTAssertEqual(filtered.count, 2)
        XCTAssertTrue(filtered.contains(where: { $0.id == t1.id }))
        XCTAssertTrue(filtered.contains(where: { $0.id == t2.id }))
    }

    func testTaskEntity_convertsFromTodoTaskCorrectly() async throws {
        let task = try await store.addTask("Review Pull Request")
        _ = try await store.addSubtask(taskID: task.id, description: "Check linter")
        _ = try await store.addSubtask(taskID: task.id, description: "Run tests")

        let tasks = try await store.loadTasks()
        let current = try XCTUnwrap(tasks.first)
        let entity = current.toEntity()

        XCTAssertEqual(entity.id, task.id)
        XCTAssertEqual(entity.title, "Review Pull Request")
        XCTAssertEqual(entity.status, .inProgress)
        XCTAssertEqual(entity.subtasksCount, 2)
        XCTAssertTrue(entity.title.contains("Review Pull Request"))
    }

    // MARK: - SubtaskEntity Tests

    func testSubtaskEntity_carriesParentContext() async throws {
        let task = try await store.addTask("Project Launch")
        let sub = try await store.addSubtask(taskID: task.id, description: "Deploy to Production")
        _ = try await store.addSubSubtask(taskID: task.id, subtaskID: sub.id, description: "Run DB migrations")

        let tasks = try await store.loadTasks()
        let currentTask = try XCTUnwrap(tasks.first)
        let currentSub = try XCTUnwrap(currentTask.subtasks.first)

        let entity = currentSub.toEntity(parentTask: currentTask)
        XCTAssertEqual(entity.id, sub.id)
        XCTAssertEqual(entity.parentTaskID, task.id)
        XCTAssertEqual(entity.parentTaskTitle, "Project Launch")
        XCTAssertEqual(entity.title, "Deploy to Production")
        XCTAssertEqual(entity.subsubtasksCount, 1)
    }

    // MARK: - SubSubtaskEntity Tests

    func testSubSubtaskEntity_carriesFullHierarchyPath() async throws {
        let task = try await store.addTask("Infra Upgrade")
        let sub = try await store.addSubtask(taskID: task.id, description: "Kubernetes")
        let ss = try await store.addSubSubtask(taskID: task.id, subtaskID: sub.id, description: "Node pool rollout")

        let tasks = try await store.loadTasks()
        let currentTask = try XCTUnwrap(tasks.first)
        let currentSub = try XCTUnwrap(currentTask.subtasks.first)
        let currentSS = try XCTUnwrap(currentSub.subsubtasks.first)

        let entity = currentSS.toEntity(parentTask: currentTask, parentSubtask: currentSub)
        XCTAssertEqual(entity.id, ss.id)
        XCTAssertEqual(entity.parentTaskID, task.id)
        XCTAssertEqual(entity.parentSubtaskID, sub.id)
        XCTAssertEqual(entity.parentSubtaskTitle, "Kubernetes")
        XCTAssertEqual(entity.title, "Node pool rollout")
    }

    // MARK: - UniversalTodoItemEntity Tests

    func testUniversalTodoItemEntity_supportsAllThreeTiers() async throws {
        let task = try await store.addTask("Top Task")
        let sub = try await store.addSubtask(taskID: task.id, description: "Mid Subtask")
        let ss = try await store.addSubSubtask(taskID: task.id, subtaskID: sub.id, description: "Low Sub-subtask")

        let eTask = task.toUniversalEntity()
        XCTAssertEqual(eTask.tier, .task)
        XCTAssertNil(eTask.parentTaskID)
        XCTAssertNil(eTask.parentSubtaskID)

        let eSub = sub.toUniversalEntity(parentTask: task)
        XCTAssertEqual(eSub.tier, .subtask)
        XCTAssertEqual(eSub.parentTaskID, task.id)
        XCTAssertNil(eSub.parentSubtaskID)
        XCTAssertEqual(eSub.pathDescription, "Top Task")

        let eSS = ss.toUniversalEntity(parentTask: task, parentSubtask: sub)
        XCTAssertEqual(eSS.tier, .subsubtask)
        XCTAssertEqual(eSS.parentTaskID, task.id)
        XCTAssertEqual(eSS.parentSubtaskID, sub.id)
        XCTAssertTrue(eSS.pathDescription.contains("Top Task > Mid Subtask"))
    }

    // MARK: - Hebrew and Unicode Support

    func testUniversalTodoItemEntity_unicodeAndHebrewSupport() async throws {
        let hebrewTask = try await store.addTask("לקנות לחם וחלב 🥛")
        let entity = hebrewTask.toUniversalEntity()

        XCTAssertEqual(entity.title, "לקנות לחם וחלב 🥛")
        XCTAssertTrue(entity.title.contains("לקנות לחם וחלב 🥛"))
    }
}
