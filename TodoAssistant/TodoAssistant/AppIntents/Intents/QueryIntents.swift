import Foundation
import AppIntents
import SwiftUI

// MARK: - ViewTasksIntent

struct ViewTasksIntent: AppIntent, Sendable {
    static let title: LocalizedStringResource = "View Tasks"
    static let description = IntentDescription("Shows your tasks in Todo Assistant, optionally filtered by status.")

    @Parameter(title: "Status Filter")
    var status: TaskStatusAppEnum?

    func perform() async throws -> some ProvidesDialog {
        let allTasks = try await TodoStore.shared.loadTasks()
        let filtered: [TodoTask]
        if let filterStatus = status {
            filtered = allTasks.filter { $0.status == filterStatus.toModelStatus }
        } else {
            filtered = allTasks
        }

        let dialogText: String
        if filtered.isEmpty {
            dialogText = status != nil
                ? "You have no tasks with status \(status!.rawValue)."
                : "Your todo list is empty."
        } else {
            let taskSummaries = filtered.prefix(5).map { "• \($0.description)" }.joined(separator: "\n")
            let countStr = status != nil
                ? "You have \(filtered.count) task(s) with status \(status!.rawValue):"
                : "You have \(filtered.count) task(s) in Todo Assistant:"
            dialogText = "\(countStr)\n\(taskSummaries)"
        }

        return .result(dialog: IntentDialog(stringLiteral: dialogText))
    }
}

// MARK: - GetTaskDetailsIntent

struct GetTaskDetailsIntent: AppIntent, Sendable {
    static let title: LocalizedStringResource = "Get Task Details"
    static let description = IntentDescription("Displays full details and subtasks for a specific task.")

    @Parameter(title: "Task")
    var task: TaskEntity

    func perform() async throws -> some ProvidesDialog {
        let allTasks = try await TodoStore.shared.loadTasks()
        guard let matched = allTasks.first(where: { $0.id == task.id }) else {
            return .result(dialog: IntentDialog("Task '\(task.title)' was not found."))
        }

        let subCount = matched.subtasks.count
        let dialogText: String
        if subCount == 0 {
            dialogText = "Task '\(matched.description)' is \(matched.status.rawValue) with no subtasks."
        } else {
            let done = matched.subtasks.filter { $0.status == .completed }.count
            dialogText = "Task '\(matched.description)' is \(matched.status.rawValue), with \(done) of \(subCount) subtasks completed."
        }

        return .result(dialog: IntentDialog(stringLiteral: dialogText))
    }
}

// MARK: - SearchTasksIntent

struct SearchTasksIntent: ShowInAppSearchResultsIntent, Sendable {
    static let title: LocalizedStringResource = "Search Tasks"
    static let description = IntentDescription("Searches tasks by title or keyword.")
    static let searchScopes: [StringSearchScope] = [.general]

    @Parameter(title: "Search Term")
    var criteria: StringSearchCriteria

    // Backward-compatible query accessor for tests and callers
    var query: String {
        get { criteria.term }
        set { criteria = StringSearchCriteria(term: newValue) }
    }

    init() {
        self.criteria = StringSearchCriteria(term: "")
    }

    init(query: String) {
        self.criteria = StringSearchCriteria(term: query)
    }

    func perform() async throws -> some ProvidesDialog {
        let allTasks = try await TodoStore.shared.loadTasks()
        let clean = criteria.term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            return .result(dialog: IntentDialog("Please provide a search term."))
        }

        let matches = allTasks.filter { task in
            task.description.localizedCaseInsensitiveContains(clean) ||
            task.subtasks.contains(where: { $0.description.localizedCaseInsensitiveContains(clean) })
        }

        let dialogText: String
        if matches.isEmpty {
            dialogText = "No tasks found matching '\(clean)'."
        } else {
            let matchLines = matches.prefix(5).map { "• \($0.description)" }.joined(separator: "\n")
            dialogText = "Found \(matches.count) task(s) matching '\(clean)':\n\(matchLines)"
        }

        return .result(dialog: IntentDialog(stringLiteral: dialogText))
    }
}

// MARK: - OpenTaskIntent

struct OpenTaskIntent: OpenIntent, Sendable {
    static let title: LocalizedStringResource = "Open Task"
    static let description = IntentDescription("Opens Todo Assistant and displays the selected task.")

    @Parameter(title: "Task")
    var target: TaskEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        NotificationCenter.default.post(name: Notification.Name("TodoAssistant.showPanel"), object: target.id)
        return .result()
    }
}

