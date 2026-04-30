import Foundation
import FoundationModels

// MARK: - Persisted data model

struct TodoTask: Codable, Identifiable, Equatable {
    let id: UUID
    var description: String
    var status: TaskStatus
    var subtasks: [Subtask]
    let createdAt: Date
    /// Subtask statuses captured just before a force-complete, keyed by subtask ID string.
    var subtaskSnapshot: [String: TaskStatus]?

    init(id: UUID, description: String, status: TaskStatus, subtasks: [Subtask], createdAt: Date) {
        self.id = id
        self.description = description
        self.status = status
        self.subtasks = subtasks
        self.createdAt = createdAt
        self.subtaskSnapshot = nil
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        description = try c.decode(String.self, forKey: .description)
        status = try c.decode(TaskStatus.self, forKey: .status)
        subtasks = try c.decodeIfPresent([Subtask].self, forKey: .subtasks) ?? []
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        subtaskSnapshot = try c.decodeIfPresent([String: TaskStatus].self, forKey: .subtaskSnapshot)
    }
}

struct Subtask: Codable, Identifiable, Equatable {
    let id: UUID
    var description: String
    var status: TaskStatus
    var subsubtasks: [SubSubtask]
    let createdAt: Date
    /// Sub-sub-task statuses captured just before a force-complete.
    var subsubtaskSnapshot: [String: TaskStatus]?

    init(id: UUID, description: String, status: TaskStatus, subsubtasks: [SubSubtask] = [], createdAt: Date) {
        self.id = id
        self.description = description
        self.status = status
        self.subsubtasks = subsubtasks
        self.createdAt = createdAt
        self.subsubtaskSnapshot = nil
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        description = try c.decode(String.self, forKey: .description)
        status = try c.decode(TaskStatus.self, forKey: .status)
        subsubtasks = try c.decodeIfPresent([SubSubtask].self, forKey: .subsubtasks) ?? []
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        subsubtaskSnapshot = try c.decodeIfPresent([String: TaskStatus].self, forKey: .subsubtaskSnapshot)
    }
}

struct SubSubtask: Codable, Identifiable, Equatable {
    let id: UUID
    var description: String
    var status: TaskStatus
    let createdAt: Date
}

enum TaskStatus: String, Codable {
    case open
    case inProgress = "in_progress"
    case completed
}

// MARK: - Generable response types for Foundation Models guided generation

@Generable
struct AssistantResponse {
    @Guide(description: "Brief message confirming what was done or answering the user")
    var message: String

    @Guide(description: "Optional task overview for status queries")
    var taskOverview: [TaskOverviewItem]?
}

@Generable
struct TaskOverviewItem {
    var name: String
    @Guide(description: "open, in_progress, or completed")
    var status: String
    @Guide(description: "Short progress note, e.g. 2/3 subtasks done")
    var progress: String
    var subtasks: [SubtaskOverviewItem]?
}

@Generable
struct SubtaskOverviewItem {
    var name: String
    var done: Bool
    var subsubtasks: [SubSubtaskOverviewItem]?
}

@Generable
struct SubSubtaskOverviewItem {
    var name: String
    var done: Bool
}
