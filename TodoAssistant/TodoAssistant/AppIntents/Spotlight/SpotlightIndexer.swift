import Foundation
#if canImport(CoreSpotlight)
import CoreSpotlight
import AppIntents

actor SpotlightIndexer {
    static let shared = SpotlightIndexer()

    private let domainIdentifier = "com.todoassistant.app.todos"

    func indexTasks(_ tasks: [TodoTask]) async {
        var items: [CSSearchableItem] = []

        for task in tasks {
            let taskItem = makeItem(
                id: task.id.uuidString,
                title: task.description,
                description: "Task [\(task.status.rawValue)] with \(task.subtasks.count) subtask(s)",
                keywords: [task.description, "task", "todo", task.status.rawValue]
            )
            taskItem.attributeSet.associateAppEntity(task.toEntity(), priority: 1)
            items.append(taskItem)

            for sub in task.subtasks {
                let subItem = makeItem(
                    id: sub.id.uuidString,
                    title: sub.description,
                    description: "Subtask of '\(task.description)' [\(sub.status.rawValue)]",
                    keywords: [sub.description, task.description, "subtask", sub.status.rawValue]
                )
                subItem.attributeSet.associateAppEntity(sub.toEntity(parentTask: task), priority: 2)
                items.append(subItem)

                for ss in sub.subsubtasks {
                    let ssItem = makeItem(
                        id: ss.id.uuidString,
                        title: ss.description,
                        description: "Sub-subtask of '\(sub.description)' under '\(task.description)' [\(ss.status.rawValue)]",
                        keywords: [ss.description, sub.description, task.description, "sub-subtask", ss.status.rawValue]
                    )
                    ssItem.attributeSet.associateAppEntity(ss.toEntity(parentTask: task, parentSubtask: sub), priority: 3)
                    items.append(ssItem)
                }
            }
        }

        do {
            try await CSSearchableIndex.default().indexSearchableItems(items)
        } catch {
            FileLogger.shared.error("Failed to index items in Spotlight: \(error)", category: "Spotlight")
        }
    }

    func deleteItems(identifiers: [String]) async {
        guard !identifiers.isEmpty else { return }
        do {
            try await CSSearchableIndex.default().deleteSearchableItems(withIdentifiers: identifiers)
        } catch {
            FileLogger.shared.error("Failed to delete items from Spotlight: \(error)", category: "Spotlight")
        }
    }

    func deleteAll() async {
        do {
            try await CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: [domainIdentifier])
        } catch {
            FileLogger.shared.error("Failed to delete domain items from Spotlight: \(error)", category: "Spotlight")
        }
    }

    private func makeItem(id: String, title: String, description: String, keywords: [String]) -> CSSearchableItem {
        let attr = CSSearchableItemAttributeSet(contentType: .text)
        attr.title = title
        attr.contentDescription = description
        attr.keywords = keywords
        return CSSearchableItem(
            uniqueIdentifier: id,
            domainIdentifier: domainIdentifier,
            attributeSet: attr
        )
    }
}
#else
actor SpotlightIndexer {
    static let shared = SpotlightIndexer()
    func indexTasks(_ tasks: [TodoTask]) async {}
    func deleteItems(identifiers: [String]) async {}
    func deleteAll() async {}
}
#endif
