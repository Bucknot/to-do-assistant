import Foundation
import AppIntents

// MARK: - TaskStatusAppEnum

enum TaskStatusAppEnum: String, AppEnum, Sendable {
    case open
    case inProgress = "in_progress"
    case completed

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Task Status")

    static let caseDisplayRepresentations: [TaskStatusAppEnum: DisplayRepresentation] = [
        .open: DisplayRepresentation(title: "Open"),
        .inProgress: DisplayRepresentation(title: "In Progress"),
        .completed: DisplayRepresentation(title: "Completed")
    ]

    var toModelStatus: TaskStatus {
        switch self {
        case .open: return .open
        case .inProgress: return .inProgress
        case .completed: return .completed
        }
    }

    init(from modelStatus: TaskStatus) {
        switch modelStatus {
        case .open: self = .open
        case .inProgress: self = .inProgress
        case .completed: self = .completed
        }
    }
}

// MARK: - TaskTierAppEnum

enum TaskTierAppEnum: String, AppEnum, Sendable {
    case task
    case subtask
    case subsubtask

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Item Level")

    static let caseDisplayRepresentations: [TaskTierAppEnum: DisplayRepresentation] = [
        .task: DisplayRepresentation(title: "Task"),
        .subtask: DisplayRepresentation(title: "Subtask"),
        .subsubtask: DisplayRepresentation(title: "Sub-subtask")
    ]
}
