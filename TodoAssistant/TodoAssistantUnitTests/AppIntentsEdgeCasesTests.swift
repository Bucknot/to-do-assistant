import XCTest
import Foundation
import AppIntents

@MainActor
final class AppIntentsEdgeCasesTests: XCTestCase {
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

    // MARK: - Cascade Completion Tests

    func testCascadingCompletion_throughAllThreeTiers() async throws {
        let task = try await store.addTask("Release v3.0")
        let sub = try await store.addSubtask(taskID: task.id, description: "Documentation")
        let ss = try await store.addSubSubtask(taskID: task.id, subtaskID: sub.id, description: "Write API guide")

        // Complete the only sub-subtask
        let completeSS = CompleteItemIntent()
        completeSS.item = ss.toUniversalEntity(parentTask: task, parentSubtask: sub)
        _ = try await completeSS.perform()

        let tasks = try await store.loadTasks()
        let reloadedTask = try XCTUnwrap(tasks.first)
        let reloadedSub = try XCTUnwrap(reloadedTask.subtasks.first)

        XCTAssertEqual(reloadedSub.status, .completed, "Completing the only sub-subtask must auto-complete the subtask")
        XCTAssertEqual(reloadedTask.status, .completed, "Completing the only subtask must auto-complete the parent task")
    }

    // MARK: - Snapshot & Reopening Tests

    func testTaskReopening_restoresSubtaskSnapshot() async throws {
        let task = try await store.addTask("Sprint Goal")
        let sub1 = try await store.addSubtask(taskID: task.id, description: "Finished subtask")
        let sub2 = try await store.addSubtask(taskID: task.id, description: "Pending subtask")

        // Complete only sub1
        _ = try await store.completeSubtask(taskID: task.id, subtaskID: sub1.id)

        // Force complete the entire task
        let completeTask = SetItemStatusIntent()
        completeTask.item = task.toUniversalEntity()
        completeTask.status = .completed
        _ = try await completeTask.perform()

        var afterComplete = try await store.loadTasks()
        XCTAssertEqual(afterComplete.first?.status, .completed)
        XCTAssertTrue(afterComplete.first?.subtasks.allSatisfy { $0.status == .completed } ?? false)

        // Reopen the task
        let reopenTask = SetItemStatusIntent()
        reopenTask.item = task.toUniversalEntity()
        reopenTask.status = .open
        _ = try await reopenTask.perform()

        let afterReopen = try await store.loadTasks()
        let reopened = try XCTUnwrap(afterReopen.first)
        XCTAssertEqual(reopened.status, .open)

        let reloadedSub1 = reopened.subtasks.first(where: { $0.id == sub1.id })
        let reloadedSub2 = reopened.subtasks.first(where: { $0.id == sub2.id })
        XCTAssertEqual(reloadedSub1?.status, .completed, "Subtask that was completed prior to task completion remains completed")
        XCTAssertEqual(reloadedSub2?.status, .open, "Subtask that was open prior to task completion is restored to open")
    }

    // MARK: - Reactivation upon adding subtask

    func testAddingSubtaskToCompletedTask_reactivatesToInProgress() async throws {
        let task = try await store.addTask("Completed Goal")
        try await store.completeTask(taskID: task.id)

        var afterDone = try await store.loadTasks()
        XCTAssertEqual(afterDone.first?.status, .completed)

        let addSub = CreateSubtaskIntent()
        addSub.parentTask = task.toEntity()
        addSub.title = "Follow-up work"
        _ = try await addSub.perform()

        let afterAdd = try await store.loadTasks()
        XCTAssertEqual(afterAdd.first?.status, .inProgress, "Adding an open subtask to a completed task must reactivate it to in_progress")
    }

    // MARK: - Concurrency Stress Test

    func testConcurrentModifications_threadSafeAndConsistent() async throws {
        let localStore = store!
        let parent = try await localStore.addTask("Concurrent Parent Task")

        await withTaskGroup(of: Void.self) { group in
            for i in 1...20 {
                group.addTask {
                    _ = try? await localStore.addSubtask(taskID: parent.id, description: "Sub \(i)")
                }
            }
        }

        let tasks = try await localStore.loadTasks()
        let reloaded = tasks.first(where: { $0.id == parent.id })
        XCTAssertEqual(reloaded?.subtasks.count, 20)
    }

    // MARK: - Performance SLA Benchmark (<50ms)

    func testQueryPerformance_underHighVolume_meetsSLA() async throws {
        // Seed 100 tasks with subtasks
        for i in 1...100 {
            let t = try await store.addTask("Load Test Item #\(i)")
            _ = try await store.addSubtask(taskID: t.id, description: "Child \(i)")
        }

        let query = TaskQuery()
        let start = CFAbsoluteTimeGetCurrent()
        let matches = try await query.entities(matching: "Load Test Item #75")
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000

        XCTAssertFalse(matches.isEmpty)
        XCTAssertLessThan(elapsedMs, 50.0, "Siri Entity query took \(elapsedMs)ms, which exceeds 50ms SLA budget")
    }
}
