import Foundation
import AppIntents
import SwiftUI

// MARK: - CreateTaskIntent

struct CreateTaskIntent: AppIntent, Sendable {
    static let title: LocalizedStringResource = "Create Task"
    static let description = IntentDescription("Creates a new task with optional subtasks in Todo Assistant.")

    @Parameter(title: "Title", requestValueDialog: "What is the title of the task?")
    var title: String

    @Parameter(title: "Subtasks")
    var subtasks: [String]?

    func perform() async throws -> some ProvidesDialog {
        NSLog("[TodoAssistant] CreateTaskIntent.perform() started with title: '%@'", title)
        FileLogger.shared.info("CreateTaskIntent.perform() started with title: '\(title)'", category: "AppIntent")

        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else {
            return .result(dialog: IntentDialog("Task title cannot be empty."))
        }

        do {
            let store = TodoStore.shared
            let task = try await store.addTask(cleanTitle)

            var addedSubCount = 0
            if let subs = subtasks {
                for s in subs {
                    let cleanSub = s.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cleanSub.isEmpty {
                        _ = try await store.addSubtask(taskID: task.id, description: cleanSub)
                        addedSubCount += 1
                    }
                }
            }

            let allTasks = try await store.loadTasks()
            await SpotlightIndexer.shared.indexTasks(allTasks)

            // Post notification so menu bar UI updates if running
            NotificationCenter.default.post(name: Notification.Name("TodoAssistant.storeUpdated"), object: nil)

            let dialogText = addedSubCount > 0
                ? "Created task '\(cleanTitle)' with \(addedSubCount) subtask(s)."
                : "Created task '\(cleanTitle)'."

            NSLog("[TodoAssistant] CreateTaskIntent success: %@", dialogText)
            FileLogger.shared.info(dialogText, category: "AppIntent")

            return .result(dialog: IntentDialog(stringLiteral: dialogText))
        } catch {
            NSLog("[TodoAssistant] CreateTaskIntent error: %@", "\(error)")
            FileLogger.shared.error("CreateTaskIntent error: \(error)", category: "AppIntent")
            throw error
        }
    }
}

// MARK: - CreateSubtaskIntent

struct CreateSubtaskIntent: AppIntent, Sendable {
    static let title: LocalizedStringResource = "Create Subtask"
    static let description = IntentDescription("Adds a new subtask to an existing task.")

    @Parameter(title: "Parent Task", requestValueDialog: "Which task should this subtask belong to?")
    var parentTask: TaskEntity

    @Parameter(title: "Subtask Title", requestValueDialog: "What is the subtask?")
    var title: String

    @Parameter(title: "Sub-subtasks")
    var subsubtasks: [String]?

    func perform() async throws -> some ProvidesDialog {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            return .result(dialog: IntentDialog("Subtask title cannot be empty."))
        }

        let store = TodoStore.shared
        let sub = try await store.addSubtask(taskID: parentTask.id, description: clean)

        var addedSSCount = 0
        if let ssubs = subsubtasks {
            for ss in ssubs {
                let cleanSS = ss.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleanSS.isEmpty {
                    _ = try await store.addSubSubtask(taskID: parentTask.id, subtaskID: sub.id, description: cleanSS)
                    addedSSCount += 1
                }
            }
        }

        let allTasks = try await store.loadTasks()
        await SpotlightIndexer.shared.indexTasks(allTasks)
        NotificationCenter.default.post(name: Notification.Name("TodoAssistant.storeUpdated"), object: nil)

        let dialogText = addedSSCount > 0
            ? "Added subtask '\(clean)' with \(addedSSCount) sub-subtask(s) to '\(parentTask.title)'."
            : "Added subtask '\(clean)' to '\(parentTask.title)'."

        return .result(dialog: IntentDialog(stringLiteral: dialogText))
    }
}

// MARK: - CreateSubSubtaskIntent

struct CreateSubSubtaskIntent: AppIntent, Sendable {
    static let title: LocalizedStringResource = "Create Sub-subtask"
    static let description = IntentDescription("Adds a sub-subtask under an existing subtask.")

    @Parameter(title: "Parent Task", requestValueDialog: "Which task is this under?")
    var parentTask: TaskEntity

    @Parameter(title: "Parent Subtask", requestValueDialog: "Which subtask is this under?")
    var parentSubtask: SubtaskEntity

    @Parameter(title: "Sub-subtask Title", requestValueDialog: "What is the sub-subtask?")
    var title: String

    func perform() async throws -> some ProvidesDialog {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            return .result(dialog: IntentDialog("Sub-subtask title cannot be empty."))
        }

        let store = TodoStore.shared
        _ = try await store.addSubSubtask(taskID: parentTask.id, subtaskID: parentSubtask.id, description: clean)

        let allTasks = try await store.loadTasks()
        await SpotlightIndexer.shared.indexTasks(allTasks)
        NotificationCenter.default.post(name: Notification.Name("TodoAssistant.storeUpdated"), object: nil)

        return .result(dialog: IntentDialog("Added sub-subtask '\(clean)' under '\(parentSubtask.title)'."))
    }
}
