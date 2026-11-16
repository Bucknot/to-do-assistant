import Foundation
import AppIntents

// MARK: - TaskQuery

struct TaskQuery: EntityQuery, EntityStringQuery, EnumerableEntityQuery, Sendable {
    func entities(for identifiers: [UUID]) async throws -> [TaskEntity] {
        let tasks = try await TodoStore.shared.loadTasks()
        let idSet = Set(identifiers)
        return tasks.filter { idSet.contains($0.id) }.map { $0.toEntity() }
    }

    func entities(matching string: String) async throws -> [TaskEntity] {
        let tasks = try await TodoStore.shared.loadTasks()
        let clean = string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !clean.isEmpty else { return [] }

        return tasks.filter { task in
            task.description.localizedCaseInsensitiveContains(clean) ||
            task.id.uuidString.lowercased().hasPrefix(clean)
        }.map { $0.toEntity() }
    }

    func allEntities() async throws -> [TaskEntity] {
        let tasks = try await TodoStore.shared.loadTasks()
        return tasks.map { $0.toEntity() }
    }
}

// MARK: - SubtaskQuery

struct SubtaskQuery: EntityQuery, EntityStringQuery, EnumerableEntityQuery, Sendable {
    func entities(for identifiers: [UUID]) async throws -> [SubtaskEntity] {
        let tasks = try await TodoStore.shared.loadTasks()
        let idSet = Set(identifiers)
        var results: [SubtaskEntity] = []

        for task in tasks {
            for sub in task.subtasks where idSet.contains(sub.id) {
                results.append(sub.toEntity(parentTask: task))
            }
        }
        return results
    }

    func entities(matching string: String) async throws -> [SubtaskEntity] {
        let tasks = try await TodoStore.shared.loadTasks()
        let clean = string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !clean.isEmpty else { return [] }

        var matches: [SubtaskEntity] = []
        for task in tasks {
            for sub in task.subtasks {
                if sub.description.localizedCaseInsensitiveContains(clean) ||
                    sub.id.uuidString.lowercased().hasPrefix(clean) ||
                    task.description.localizedCaseInsensitiveContains(clean) {
                    matches.append(sub.toEntity(parentTask: task))
                }
            }
        }
        return matches
    }

    func allEntities() async throws -> [SubtaskEntity] {
        let tasks = try await TodoStore.shared.loadTasks()
        var all: [SubtaskEntity] = []
        for task in tasks {
            for sub in task.subtasks {
                all.append(sub.toEntity(parentTask: task))
            }
        }
        return all
    }
}

// MARK: - SubSubtaskQuery

struct SubSubtaskQuery: EntityQuery, EntityStringQuery, EnumerableEntityQuery, Sendable {
    func entities(for identifiers: [UUID]) async throws -> [SubSubtaskEntity] {
        let tasks = try await TodoStore.shared.loadTasks()
        let idSet = Set(identifiers)
        var results: [SubSubtaskEntity] = []

        for task in tasks {
            for sub in task.subtasks {
                for ss in sub.subsubtasks where idSet.contains(ss.id) {
                    results.append(ss.toEntity(parentTask: task, parentSubtask: sub))
                }
            }
        }
        return results
    }

    func entities(matching string: String) async throws -> [SubSubtaskEntity] {
        let tasks = try await TodoStore.shared.loadTasks()
        let clean = string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !clean.isEmpty else { return [] }

        var matches: [SubSubtaskEntity] = []
        for task in tasks {
            for sub in task.subtasks {
                for ss in sub.subsubtasks {
                    if ss.description.localizedCaseInsensitiveContains(clean) ||
                        ss.id.uuidString.lowercased().hasPrefix(clean) ||
                        sub.description.localizedCaseInsensitiveContains(clean) {
                        matches.append(ss.toEntity(parentTask: task, parentSubtask: sub))
                    }
                }
            }
        }
        return matches
    }

    func allEntities() async throws -> [SubSubtaskEntity] {
        let tasks = try await TodoStore.shared.loadTasks()
        var all: [SubSubtaskEntity] = []
        for task in tasks {
            for sub in task.subtasks {
                for ss in sub.subsubtasks {
                    all.append(ss.toEntity(parentTask: task, parentSubtask: sub))
                }
            }
        }
        return all
    }
}

// MARK: - UniversalTodoItemQuery (All 3 Tiers)

struct UniversalTodoItemQuery: EntityQuery, EntityStringQuery, EnumerableEntityQuery, Sendable {
    func entities(for identifiers: [UUID]) async throws -> [TodoItemEntity] {
        let tasks = try await TodoStore.shared.loadTasks()
        let idSet = Set(identifiers)
        var results: [TodoItemEntity] = []

        for task in tasks {
            if idSet.contains(task.id) {
                results.append(task.toUniversalEntity())
            }
            for sub in task.subtasks {
                if idSet.contains(sub.id) {
                    results.append(sub.toUniversalEntity(parentTask: task))
                }
                for ss in sub.subsubtasks {
                    if idSet.contains(ss.id) {
                        results.append(ss.toUniversalEntity(parentTask: task, parentSubtask: sub))
                    }
                }
            }
        }
        return results
    }

    func entities(matching string: String) async throws -> [TodoItemEntity] {
        let tasks = try await TodoStore.shared.loadTasks()
        let clean = string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !clean.isEmpty else { return [] }

        var matches: [TodoItemEntity] = []
        for task in tasks {
            if task.description.localizedCaseInsensitiveContains(clean) ||
                task.id.uuidString.lowercased().hasPrefix(clean) {
                matches.append(task.toUniversalEntity())
            }
            for sub in task.subtasks {
                if sub.description.localizedCaseInsensitiveContains(clean) ||
                    sub.id.uuidString.lowercased().hasPrefix(clean) {
                    matches.append(sub.toUniversalEntity(parentTask: task))
                }
                for ss in sub.subsubtasks {
                    if ss.description.localizedCaseInsensitiveContains(clean) ||
                        ss.id.uuidString.lowercased().hasPrefix(clean) {
                        matches.append(ss.toUniversalEntity(parentTask: task, parentSubtask: sub))
                    }
                }
            }
        }
        return matches
    }

    func allEntities() async throws -> [TodoItemEntity] {
        let tasks = try await TodoStore.shared.loadTasks()
        var all: [TodoItemEntity] = []
        for task in tasks {
            all.append(task.toUniversalEntity())
            for sub in task.subtasks {
                all.append(sub.toUniversalEntity(parentTask: task))
                for ss in sub.subsubtasks {
                    all.append(ss.toUniversalEntity(parentTask: task, parentSubtask: sub))
                }
            }
        }
        return all
    }
}
