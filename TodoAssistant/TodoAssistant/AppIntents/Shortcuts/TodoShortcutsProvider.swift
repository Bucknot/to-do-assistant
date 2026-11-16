import Foundation
import AppIntents

struct TodoShortcutsProvider: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ViewTasksIntent(),
            phrases: [
                "Show my tasks in \(.applicationName)",
                "Show \(.applicationName) tasks",
                "What are my todos in \(.applicationName)?",
                "List my tasks in \(.applicationName)",
                "Get my tasks from \(.applicationName)",
                "View \(.applicationName)"
            ],
            shortTitle: "View Tasks",
            systemImageName: "checklist"
        )

        AppShortcut(
            intent: CreateTaskIntent(),
            phrases: [
                "Add a task in \(.applicationName)",
                "Create a task in \(.applicationName)",
                "Create a todo in \(.applicationName)",
                "New task in \(.applicationName)"
            ],
            shortTitle: "Create Task",
            systemImageName: "plus.circle"
        )

        AppShortcut(
            intent: CompleteItemIntent(),
            phrases: [
                "Complete \(\.$item) in \(.applicationName)",
                "Mark \(\.$item) done in \(.applicationName)",
                "Complete item in \(.applicationName)",
                "Mark done in \(.applicationName)"
            ],
            shortTitle: "Complete Item",
            systemImageName: "checkmark.circle"
        )

        AppShortcut(
            intent: SearchTasksIntent(),
            phrases: [
                "Search \(.applicationName)",
                "Search tasks in \(.applicationName)"
            ],
            shortTitle: "Search Tasks",
            systemImageName: "magnifyingglass"
        )

        AppShortcut(
            intent: UndoIntent(),
            phrases: [
                "Undo in \(.applicationName)",
                "Undo last action in \(.applicationName)"
            ],
            shortTitle: "Undo",
            systemImageName: "arrow.uturn.backward"
        )
    }
}
