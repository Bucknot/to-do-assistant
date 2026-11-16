import Foundation
import AppIntents
import CoreSpotlight
import CoreTransferable

// MARK: - TaskEntity (Top-level Task)

struct TaskEntity: AppEntity, Identifiable, IndexedEntity, Transferable, Sendable {
    static let defaultQuery = TaskQuery()
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Task")

    var id: UUID

    @Property(title: "Title")
    var title: String

    @Property(title: "Status")
    var status: TaskStatusAppEnum

    @Property(title: "Subtasks Count")
    var subtasksCount: Int

    @Property(title: "Created At")
    var createdAt: Date

    init(id: UUID, title: String, status: TaskStatusAppEnum, subtasksCount: Int, createdAt: Date) {
        self.id = id
        self.title = title
        self.status = status
        self.subtasksCount = subtasksCount
        self.createdAt = createdAt
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(title)",
            subtitle: "\(status.rawValue) • \(subtasksCount) subtask(s)"
        )
    }

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: \.title)
    }

    var attributeSet: CSSearchableItemAttributeSet {
        let attrs = CSSearchableItemAttributeSet(contentType: .text)
        attrs.title = title
        attrs.contentDescription = "Task [\(status.rawValue)] with \(subtasksCount) subtasks"
        attrs.keywords = [title, "task", "todo", status.rawValue]
        return attrs
    }
}

// MARK: - SubtaskEntity (Second-tier Item)

struct SubtaskEntity: AppEntity, Identifiable, IndexedEntity, Transferable, Sendable {
    static let defaultQuery = SubtaskQuery()
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Subtask")

    var id: UUID
    var parentTaskID: UUID

    @Property(title: "Parent Task Title")
    var parentTaskTitle: String

    @Property(title: "Title")
    var title: String

    @Property(title: "Status")
    var status: TaskStatusAppEnum

    @Property(title: "Sub-subtasks Count")
    var subsubtasksCount: Int

    @Property(title: "Created At")
    var createdAt: Date

    init(id: UUID, parentTaskID: UUID, parentTaskTitle: String, title: String, status: TaskStatusAppEnum, subsubtasksCount: Int, createdAt: Date) {
        self.id = id
        self.parentTaskID = parentTaskID
        self.parentTaskTitle = parentTaskTitle
        self.title = title
        self.status = status
        self.subsubtasksCount = subsubtasksCount
        self.createdAt = createdAt
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(title)",
            subtitle: "Subtask of '\(parentTaskTitle)' • \(status.rawValue)"
        )
    }

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: \.title)
    }

    var attributeSet: CSSearchableItemAttributeSet {
        let attrs = CSSearchableItemAttributeSet(contentType: .text)
        attrs.title = title
        attrs.contentDescription = "Subtask of '\(parentTaskTitle)' [\(status.rawValue)]"
        attrs.keywords = [title, parentTaskTitle, "subtask", status.rawValue]
        return attrs
    }
}

// MARK: - SubSubtaskEntity (Third-tier Item)

struct SubSubtaskEntity: AppEntity, Identifiable, IndexedEntity, Transferable, Sendable {
    static let defaultQuery = SubSubtaskQuery()
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Sub-subtask")

    var id: UUID
    var parentTaskID: UUID
    var parentSubtaskID: UUID

    @Property(title: "Parent Subtask Title")
    var parentSubtaskTitle: String

    @Property(title: "Title")
    var title: String

    @Property(title: "Status")
    var status: TaskStatusAppEnum

    @Property(title: "Created At")
    var createdAt: Date

    init(id: UUID, parentTaskID: UUID, parentSubtaskID: UUID, parentSubtaskTitle: String, title: String, status: TaskStatusAppEnum, createdAt: Date) {
        self.id = id
        self.parentTaskID = parentTaskID
        self.parentSubtaskID = parentSubtaskID
        self.parentSubtaskTitle = parentSubtaskTitle
        self.title = title
        self.status = status
        self.createdAt = createdAt
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(title)",
            subtitle: "Under '\(parentSubtaskTitle)' • \(status.rawValue)"
        )
    }

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: \.title)
    }

    var attributeSet: CSSearchableItemAttributeSet {
        let attrs = CSSearchableItemAttributeSet(contentType: .text)
        attrs.title = title
        attrs.contentDescription = "Sub-subtask of '\(parentSubtaskTitle)' [\(status.rawValue)]"
        attrs.keywords = [title, parentSubtaskTitle, "subsubtask", "sub-subtask", status.rawValue]
        return attrs
    }
}

// MARK: - TodoItemEntity (Unified Cross-Tier Entity)

struct TodoItemEntity: AppEntity, Identifiable, IndexedEntity, Transferable, Sendable {
    static let defaultQuery = UniversalTodoItemQuery()
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Todo Item")

    var id: UUID

    @Property(title: "Title")
    var title: String

    @Property(title: "Tier")
    var tier: TaskTierAppEnum

    @Property(title: "Status")
    var status: TaskStatusAppEnum

    var parentTaskID: UUID?
    var parentSubtaskID: UUID?

    @Property(title: "Path Description")
    var pathDescription: String

    init(id: UUID, title: String, tier: TaskTierAppEnum, status: TaskStatusAppEnum, parentTaskID: UUID? = nil, parentSubtaskID: UUID? = nil, pathDescription: String = "") {
        self.id = id
        self.title = title
        self.tier = tier
        self.status = status
        self.parentTaskID = parentTaskID
        self.parentSubtaskID = parentSubtaskID
        self.pathDescription = pathDescription
    }

    var displayRepresentation: DisplayRepresentation {
        let subText: String
        if pathDescription.isEmpty {
            subText = "\(tier.rawValue.capitalized) • \(status.rawValue)"
        } else {
            subText = "\(tier.rawValue.capitalized) in '\(pathDescription)' • \(status.rawValue)"
        }
        return DisplayRepresentation(
            title: "\(title)",
            subtitle: "\(subText)"
        )
    }

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: \.title)
    }

    var attributeSet: CSSearchableItemAttributeSet {
        let attrs = CSSearchableItemAttributeSet(contentType: .text)
        attrs.title = title
        attrs.contentDescription = "\(tier.rawValue.capitalized): \(title) (\(status.rawValue))"
        attrs.keywords = [title, tier.rawValue, status.rawValue, pathDescription]
        return attrs
    }
}

// MARK: - Model Converters

extension TodoTask {
    func toEntity() -> TaskEntity {
        TaskEntity(
            id: id,
            title: description,
            status: TaskStatusAppEnum(from: status),
            subtasksCount: subtasks.count,
            createdAt: createdAt
        )
    }

    func toUniversalEntity() -> TodoItemEntity {
        TodoItemEntity(
            id: id,
            title: description,
            tier: .task,
            status: TaskStatusAppEnum(from: status),
            parentTaskID: nil,
            parentSubtaskID: nil,
            pathDescription: ""
        )
    }
}

extension Subtask {
    func toEntity(parentTask: TodoTask) -> SubtaskEntity {
        SubtaskEntity(
            id: id,
            parentTaskID: parentTask.id,
            parentTaskTitle: parentTask.description,
            title: description,
            status: TaskStatusAppEnum(from: status),
            subsubtasksCount: subsubtasks.count,
            createdAt: createdAt
        )
    }

    func toUniversalEntity(parentTask: TodoTask) -> TodoItemEntity {
        TodoItemEntity(
            id: id,
            title: description,
            tier: .subtask,
            status: TaskStatusAppEnum(from: status),
            parentTaskID: parentTask.id,
            parentSubtaskID: nil,
            pathDescription: parentTask.description
        )
    }
}

extension SubSubtask {
    func toEntity(parentTask: TodoTask, parentSubtask: Subtask) -> SubSubtaskEntity {
        SubSubtaskEntity(
            id: id,
            parentTaskID: parentTask.id,
            parentSubtaskID: parentSubtask.id,
            parentSubtaskTitle: parentSubtask.description,
            title: description,
            status: TaskStatusAppEnum(from: status),
            createdAt: createdAt
        )
    }

    func toUniversalEntity(parentTask: TodoTask, parentSubtask: Subtask) -> TodoItemEntity {
        TodoItemEntity(
            id: id,
            title: description,
            tier: .subsubtask,
            status: TaskStatusAppEnum(from: status),
            parentTaskID: parentTask.id,
            parentSubtaskID: parentSubtask.id,
            pathDescription: "\(parentTask.description) > \(parentSubtask.description)"
        )
    }
}
