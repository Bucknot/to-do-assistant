import Foundation
import Combine
import SwiftUI

actor TodoStore {
    private let fileURL: URL
    private var cachedTasks: [TodoTask]?
    private var history = TodoStoreHistory()
    private var lastFileModDate: Date?

    static let shared: TodoStore = {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory,
                                                        in: .userDomainMask).first else {
            fatalError("Application Support directory unavailable — cannot proceed.")
        }
        let dir = appSupport.appendingPathComponent("TodoAssistant", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            FileLogger.shared.error("Failed to create data directory: \(error)", category: "TodoStore")
        }
        return TodoStore(fileURL: dir.appendingPathComponent("todos.json"))
    }()

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    // MARK: - Read

    func loadTasks() throws -> [TodoTask] {
        let currentModDate = (try? FileManager.default.attributesOfItem(atPath: fileURL.path))?[.modificationDate] as? Date
        if let cached = cachedTasks, let current = currentModDate, let last = lastFileModDate, current <= last {
            return cached
        }
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        let data = try Data(contentsOf: fileURL)
        if data.isEmpty { return [] }
        // Try new UUID format first
        do {
            let tasks = try JSONDecoder.iso8601.decode([TodoTask].self, from: data)
            cachedTasks = tasks
            lastFileModDate = currentModDate
            return tasks
        } catch {
            // Fall back to legacy integer-ID format and migrate
            let legacy = try JSONDecoder.iso8601.decode([LegacyTodoTask].self, from: data)
            let migrated = legacy.map { $0.migrate() }
            FileLogger.shared.info("Migrated \(migrated.count) tasks from integer IDs to UUIDs", category: "TodoStore")
            try save(migrated)
            return migrated
        }
    }

    // MARK: - Write

    private func save(_ tasks: [TodoTask]) throws {
        history.record(cachedTasks ?? [])
        let data = try JSONEncoder.iso8601Pretty.encode(tasks)
        try data.write(to: fileURL, options: .atomic)
        cachedTasks = tasks
        lastFileModDate = (try? FileManager.default.attributesOfItem(atPath: fileURL.path))?[.modificationDate] as? Date
        Task {
            await SpotlightIndexer.shared.indexTasks(tasks)
        }
    }

    // MARK: - Undo/Redo

    func undo() throws {
        let current = try loadTasks()
        guard let previous = history.undo(current: current) else { return }
        let data = try JSONEncoder.iso8601Pretty.encode(previous)
        try data.write(to: fileURL, options: .atomic)
        cachedTasks = previous
        Task {
            await SpotlightIndexer.shared.indexTasks(previous)
        }
    }

    func redo() throws {
        let current = try loadTasks()
        guard let next = history.redo(current: current) else { return }
        let data = try JSONEncoder.iso8601Pretty.encode(next)
        try data.write(to: fileURL, options: .atomic)
        cachedTasks = next
        Task {
            await SpotlightIndexer.shared.indexTasks(next)
        }
    }

    var canUndo: Bool { history.canUndo }
    var canRedo: Bool { history.canRedo }

    // MARK: - Task operations

    func addTask(_ description: String) throws -> TodoTask {
        var tasks = try loadTasks()
        let task = TodoTask(id: UUID(), description: description, status: .open, subtasks: [], createdAt: Date())
        tasks.insert(task, at: 0)
        try save(tasks)
        return task
    }

    func addSubtask(taskID: UUID, description: String) throws -> Subtask {
        var tasks = try loadTasks()
        guard let idx = tasks.firstIndex(where: { $0.id == taskID }) else {
            throw TodoError.taskNotFound(taskID)
        }
        let sub = Subtask(id: UUID(), description: description, status: .open, createdAt: Date())
        tasks[idx].subtasks.append(sub)
        if tasks[idx].status != .inProgress {
            tasks[idx].status = .inProgress
        }
        try save(tasks)
        return sub
    }

    @discardableResult
    func completeSubtask(taskID: UUID, subtaskID: UUID) throws -> Bool {
        var tasks = try loadTasks()
        guard let idx = tasks.firstIndex(where: { $0.id == taskID }) else {
            throw TodoError.taskNotFound(taskID)
        }
        guard let subIdx = tasks[idx].subtasks.firstIndex(where: { $0.id == subtaskID }) else {
            throw TodoError.subtaskNotFound(taskID, subtaskID)
        }
        tasks[idx].subtasks[subIdx].status = .completed
        for ssIdx in tasks[idx].subtasks[subIdx].subsubtasks.indices {
            tasks[idx].subtasks[subIdx].subsubtasks[ssIdx].status = .completed
        }
        let allDone = !tasks[idx].subtasks.isEmpty && tasks[idx].subtasks.allSatisfy { $0.status == .completed }
        if allDone {
            tasks[idx].status = .completed
        }
        try save(tasks)
        return allDone
    }

    func completeTask(taskID: UUID) throws {
        var tasks = try loadTasks()
        guard let idx = tasks.firstIndex(where: { $0.id == taskID }) else {
            throw TodoError.taskNotFound(taskID)
        }
        tasks[idx].status = .completed
        for i in tasks[idx].subtasks.indices {
            tasks[idx].subtasks[i].status = .completed
            for j in tasks[idx].subtasks[i].subsubtasks.indices {
                tasks[idx].subtasks[i].subsubtasks[j].status = .completed
            }
        }
        try save(tasks)
    }

    func updateTask(taskID: UUID, newDescription: String) throws {
        var tasks = try loadTasks()
        guard let idx = tasks.firstIndex(where: { $0.id == taskID }) else {
            throw TodoError.taskNotFound(taskID)
        }
        tasks[idx].description = newDescription
        try save(tasks)
    }

    func updateSubtask(taskID: UUID, subtaskID: UUID, newDescription: String) throws {
        var tasks = try loadTasks()
        guard let idx = tasks.firstIndex(where: { $0.id == taskID }) else {
            throw TodoError.taskNotFound(taskID)
        }
        guard let subIdx = tasks[idx].subtasks.firstIndex(where: { $0.id == subtaskID }) else {
            throw TodoError.subtaskNotFound(taskID, subtaskID)
        }
        tasks[idx].subtasks[subIdx].description = newDescription
        try save(tasks)
    }

    func deleteTask(taskID: UUID) throws {
        var tasks = try loadTasks()
        guard let idx = tasks.firstIndex(where: { $0.id == taskID }) else {
            throw TodoError.taskNotFound(taskID)
        }
        tasks.remove(at: idx)
        try save(tasks)
    }

    func deleteSubtask(taskID: UUID, subtaskID: UUID) throws {
        var tasks = try loadTasks()
        guard let idx = tasks.firstIndex(where: { $0.id == taskID }) else {
            throw TodoError.taskNotFound(taskID)
        }
        guard let subIdx = tasks[idx].subtasks.firstIndex(where: { $0.id == subtaskID }) else {
            throw TodoError.subtaskNotFound(taskID, subtaskID)
        }
        tasks[idx].subtasks.remove(at: subIdx)
        try save(tasks)
    }

    func setTaskStatus(taskID: UUID, status: TaskStatus) throws {
        var tasks = try loadTasks()
        guard let idx = tasks.firstIndex(where: { $0.id == taskID }) else {
            throw TodoError.taskNotFound(taskID)
        }
        if status == .completed {
            tasks[idx].subtaskSnapshot = Dictionary(
                uniqueKeysWithValues: tasks[idx].subtasks.map { ($0.id.uuidString, $0.status) }
            )
            for i in tasks[idx].subtasks.indices {
                tasks[idx].subtasks[i].subsubtaskSnapshot = Dictionary(
                    uniqueKeysWithValues: tasks[idx].subtasks[i].subsubtasks.map { ($0.id.uuidString, $0.status) }
                )
                tasks[idx].subtasks[i].status = .completed
                for j in tasks[idx].subtasks[i].subsubtasks.indices {
                    tasks[idx].subtasks[i].subsubtasks[j].status = .completed
                }
            }
        } else {
            if let snapshot = tasks[idx].subtaskSnapshot {
                for i in tasks[idx].subtasks.indices {
                    if let saved = snapshot[tasks[idx].subtasks[i].id.uuidString] {
                        tasks[idx].subtasks[i].status = saved
                    }
                    if let ssSnapshot = tasks[idx].subtasks[i].subsubtaskSnapshot {
                        for j in tasks[idx].subtasks[i].subsubtasks.indices {
                            if let saved = ssSnapshot[tasks[idx].subtasks[i].subsubtasks[j].id.uuidString] {
                                tasks[idx].subtasks[i].subsubtasks[j].status = saved
                            }
                        }
                        tasks[idx].subtasks[i].subsubtaskSnapshot = nil
                    }
                }
                tasks[idx].subtaskSnapshot = nil
            }
        }
        tasks[idx].status = status
        try save(tasks)
    }

    func setSubtaskStatus(taskID: UUID, subtaskID: UUID, status: TaskStatus) throws {
        var tasks = try loadTasks()
        guard let idx = tasks.firstIndex(where: { $0.id == taskID }) else {
            throw TodoError.taskNotFound(taskID)
        }
        guard let subIdx = tasks[idx].subtasks.firstIndex(where: { $0.id == subtaskID }) else {
            throw TodoError.subtaskNotFound(taskID, subtaskID)
        }
        if status == .completed {
            for j in tasks[idx].subtasks[subIdx].subsubtasks.indices {
                tasks[idx].subtasks[subIdx].subsubtasks[j].status = .completed
            }
        } else {
            if let ssSnapshot = tasks[idx].subtasks[subIdx].subsubtaskSnapshot {
                for j in tasks[idx].subtasks[subIdx].subsubtasks.indices {
                    if let saved = ssSnapshot[tasks[idx].subtasks[subIdx].subsubtasks[j].id.uuidString] {
                        tasks[idx].subtasks[subIdx].subsubtasks[j].status = saved
                    }
                }
                tasks[idx].subtasks[subIdx].subsubtaskSnapshot = nil
            }
        }
        tasks[idx].subtasks[subIdx].status = status
        if status == .completed {
            let allDone = tasks[idx].subtasks.allSatisfy { $0.status == .completed }
            if allDone { tasks[idx].status = .completed }
        }
        try save(tasks)
    }

    // MARK: - Sub-sub-task operations

    func addSubSubtask(taskID: UUID, subtaskID: UUID, description: String) throws -> SubSubtask {
        var tasks = try loadTasks()
        guard let idx = tasks.firstIndex(where: { $0.id == taskID }) else {
            throw TodoError.taskNotFound(taskID)
        }
        guard let subIdx = tasks[idx].subtasks.firstIndex(where: { $0.id == subtaskID }) else {
            throw TodoError.subtaskNotFound(taskID, subtaskID)
        }
        let ss = SubSubtask(id: UUID(), description: description, status: .open, createdAt: Date())
        tasks[idx].subtasks[subIdx].subsubtasks.append(ss)
        if tasks[idx].subtasks[subIdx].status != .inProgress {
            tasks[idx].subtasks[subIdx].status = .inProgress
        }
        if tasks[idx].status != .inProgress {
            tasks[idx].status = .inProgress
        }
        try save(tasks)
        return ss
    }

    @discardableResult
    func completeSubSubtask(taskID: UUID, subtaskID: UUID, subsubtaskID: UUID) throws -> Bool {
        var tasks = try loadTasks()
        guard let idx = tasks.firstIndex(where: { $0.id == taskID }) else {
            throw TodoError.taskNotFound(taskID)
        }
        guard let subIdx = tasks[idx].subtasks.firstIndex(where: { $0.id == subtaskID }) else {
            throw TodoError.subtaskNotFound(taskID, subtaskID)
        }
        guard let ssIdx = tasks[idx].subtasks[subIdx].subsubtasks.firstIndex(where: { $0.id == subsubtaskID }) else {
            throw TodoError.subsubtaskNotFound(taskID, subtaskID, subsubtaskID)
        }
        tasks[idx].subtasks[subIdx].subsubtasks[ssIdx].status = .completed
        let allSubSubsDone = !tasks[idx].subtasks[subIdx].subsubtasks.isEmpty
            && tasks[idx].subtasks[subIdx].subsubtasks.allSatisfy { $0.status == .completed }
        if allSubSubsDone {
            tasks[idx].subtasks[subIdx].status = .completed
            let allSubsDone = tasks[idx].subtasks.allSatisfy { $0.status == .completed }
            if allSubsDone { tasks[idx].status = .completed }
        }
        try save(tasks)
        return allSubSubsDone
    }

    func updateSubSubtask(taskID: UUID, subtaskID: UUID, subsubtaskID: UUID, newDescription: String) throws {
        var tasks = try loadTasks()
        guard let idx = tasks.firstIndex(where: { $0.id == taskID }) else {
            throw TodoError.taskNotFound(taskID)
        }
        guard let subIdx = tasks[idx].subtasks.firstIndex(where: { $0.id == subtaskID }) else {
            throw TodoError.subtaskNotFound(taskID, subtaskID)
        }
        guard let ssIdx = tasks[idx].subtasks[subIdx].subsubtasks.firstIndex(where: { $0.id == subsubtaskID }) else {
            throw TodoError.subsubtaskNotFound(taskID, subtaskID, subsubtaskID)
        }
        tasks[idx].subtasks[subIdx].subsubtasks[ssIdx].description = newDescription
        try save(tasks)
    }

    func deleteSubSubtask(taskID: UUID, subtaskID: UUID, subsubtaskID: UUID) throws {
        var tasks = try loadTasks()
        guard let idx = tasks.firstIndex(where: { $0.id == taskID }) else {
            throw TodoError.taskNotFound(taskID)
        }
        guard let subIdx = tasks[idx].subtasks.firstIndex(where: { $0.id == subtaskID }) else {
            throw TodoError.subtaskNotFound(taskID, subtaskID)
        }
        guard let ssIdx = tasks[idx].subtasks[subIdx].subsubtasks.firstIndex(where: { $0.id == subsubtaskID }) else {
            throw TodoError.subsubtaskNotFound(taskID, subtaskID, subsubtaskID)
        }
        tasks[idx].subtasks[subIdx].subsubtasks.remove(at: ssIdx)
        try save(tasks)
    }

    func setSubSubtaskStatus(taskID: UUID, subtaskID: UUID, subsubtaskID: UUID, status: TaskStatus) throws {
        var tasks = try loadTasks()
        guard let idx = tasks.firstIndex(where: { $0.id == taskID }) else {
            throw TodoError.taskNotFound(taskID)
        }
        guard let subIdx = tasks[idx].subtasks.firstIndex(where: { $0.id == subtaskID }) else {
            throw TodoError.subtaskNotFound(taskID, subtaskID)
        }
        guard let ssIdx = tasks[idx].subtasks[subIdx].subsubtasks.firstIndex(where: { $0.id == subsubtaskID }) else {
            throw TodoError.subsubtaskNotFound(taskID, subtaskID, subsubtaskID)
        }
        tasks[idx].subtasks[subIdx].subsubtasks[ssIdx].status = status
        if status == .completed {
            let allDone = tasks[idx].subtasks[subIdx].subsubtasks.allSatisfy { $0.status == .completed }
            if allDone {
                tasks[idx].subtasks[subIdx].status = .completed
                let allSubsDone = tasks[idx].subtasks.allSatisfy { $0.status == .completed }
                if allSubsDone { tasks[idx].status = .completed }
            }
        }
        try save(tasks)
    }

    func saveTaskOrder(_ orderedIDs: [UUID]) throws {
        let tasks = try loadTasks()
        var reordered: [TodoTask] = []
        for id in orderedIDs {
            if let task = tasks.first(where: { $0.id == id }) {
                reordered.append(task)
            }
        }
        for task in tasks where !orderedIDs.contains(task.id) {
            reordered.append(task)
        }
        try save(reordered)
    }

    /// Compact summary suitable for injecting into an LLM prompt context.
    func promptSummary() throws -> String {
        PromptContext.buildSummary(from: try loadTasks())
    }
}

// MARK: - Errors

enum TodoError: LocalizedError {
    case taskNotFound(UUID)
    case subtaskNotFound(UUID, UUID)
    case subsubtaskNotFound(UUID, UUID, UUID)

    var errorDescription: String? {
        switch self {
        case .taskNotFound(let id): return "Task \(id.uuidString.prefix(8)) not found"
        case .subtaskNotFound(let tid, let sid): return "Subtask \(sid.uuidString.prefix(8)) not found in task \(tid.uuidString.prefix(8))"
        case .subsubtaskNotFound(let tid, let sid, let ssid): return "Sub-subtask \(ssid.uuidString.prefix(8)) not found in subtask \(sid.uuidString.prefix(8)) of task \(tid.uuidString.prefix(8))"
        }
    }
}

// MARK: - Observable ViewModel wrapping TodoStore for reactive UI

@MainActor
final class TodoStoreViewModel: ObservableObject {
    static let shared = TodoStoreViewModel()

    @Published var tasks: [TodoTask] = []
    @Published var canUndo = false
    @Published var canRedo = false
    let store: TodoStore

    init(store: TodoStore = .shared) {
        self.store = store
        Task { await reload() }
        NotificationCenter.default.addObserver(
            forName: Notification.Name("TodoAssistant.storeUpdated"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.reload()
                await self?.refreshUndoState()
            }
        }
    }

    func reload() async {
        do {
            let newTasks = try await store.loadTasks()
            // Skip identical reloads (e.g. storeUpdated echoes) so they don't diff and
            // re-render the whole board mid-animation.
            guard newTasks != tasks else { return }
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                tasks = newTasks
            }
        } catch {
            FileLogger.shared.error("Failed to reload tasks: \(error)", category: "Store")
        }
    }

    private func refreshUndoState() async {
        canUndo = await store.canUndo
        canRedo = await store.canRedo
    }

    func undo() async throws {
        try await store.undo()
        await reload()
        await refreshUndoState()
    }

    func redo() async throws {
        try await store.redo()
        await reload()
        await refreshUndoState()
    }

    @discardableResult
    func addTask(_ description: String) async throws -> TodoTask {
        let task = try await store.addTask(description)
        await reload()
        await refreshUndoState()
        return task
    }

    @discardableResult
    func addSubtask(taskID: UUID, description: String) async throws -> Subtask {
        let sub = try await store.addSubtask(taskID: taskID, description: description)
        await reload()
        await refreshUndoState()
        return sub
    }

    @discardableResult
    func completeSubtask(taskID: UUID, subtaskID: UUID) async throws -> Bool {
        let auto = try await store.completeSubtask(taskID: taskID, subtaskID: subtaskID)
        await reload()
        await refreshUndoState()
        return auto
    }

    func completeTask(taskID: UUID) async throws {
        try await store.completeTask(taskID: taskID)
        await reload()
        await refreshUndoState()
    }

    func updateTask(taskID: UUID, newDescription: String) async throws {
        try await store.updateTask(taskID: taskID, newDescription: newDescription)
        await reload()
        await refreshUndoState()
    }

    func updateSubtask(taskID: UUID, subtaskID: UUID, newDescription: String) async throws {
        try await store.updateSubtask(taskID: taskID, subtaskID: subtaskID, newDescription: newDescription)
        await reload()
        await refreshUndoState()
    }

    func deleteTask(taskID: UUID) async throws {
        try await store.deleteTask(taskID: taskID)
        await reload()
        await refreshUndoState()
    }

    func deleteSubtask(taskID: UUID, subtaskID: UUID) async throws {
        try await store.deleteSubtask(taskID: taskID, subtaskID: subtaskID)
        await reload()
        await refreshUndoState()
    }

    func setTaskStatus(taskID: UUID, status: TaskStatus) async throws {
        try await store.setTaskStatus(taskID: taskID, status: status)
        await reload()
        await refreshUndoState()
    }

    func setSubtaskStatus(taskID: UUID, subtaskID: UUID, status: TaskStatus) async throws {
        try await store.setSubtaskStatus(taskID: taskID, subtaskID: subtaskID, status: status)
        await reload()
        await refreshUndoState()
    }

    @discardableResult
    func addSubSubtask(taskID: UUID, subtaskID: UUID, description: String) async throws -> SubSubtask {
        let ss = try await store.addSubSubtask(taskID: taskID, subtaskID: subtaskID, description: description)
        await reload()
        await refreshUndoState()
        return ss
    }

    @discardableResult
    func completeSubSubtask(taskID: UUID, subtaskID: UUID, subsubtaskID: UUID) async throws -> Bool {
        let auto = try await store.completeSubSubtask(taskID: taskID, subtaskID: subtaskID, subsubtaskID: subsubtaskID)
        await reload()
        await refreshUndoState()
        return auto
    }

    func updateSubSubtask(taskID: UUID, subtaskID: UUID, subsubtaskID: UUID, newDescription: String) async throws {
        try await store.updateSubSubtask(taskID: taskID, subtaskID: subtaskID, subsubtaskID: subsubtaskID, newDescription: newDescription)
        await reload()
        await refreshUndoState()
    }

    func deleteSubSubtask(taskID: UUID, subtaskID: UUID, subsubtaskID: UUID) async throws {
        try await store.deleteSubSubtask(taskID: taskID, subtaskID: subtaskID, subsubtaskID: subsubtaskID)
        await reload()
        await refreshUndoState()
    }

    func setSubSubtaskStatus(taskID: UUID, subtaskID: UUID, subsubtaskID: UUID, status: TaskStatus) async throws {
        try await store.setSubSubtaskStatus(taskID: taskID, subtaskID: subtaskID, subsubtaskID: subsubtaskID, status: status)
        await reload()
        await refreshUndoState()
    }

    func reorderTask(movingID: UUID, toBeforeID: UUID) {
        guard let fromIdx = tasks.firstIndex(where: { $0.id == movingID }),
              let toIdx = tasks.firstIndex(where: { $0.id == toBeforeID }),
              fromIdx != toIdx else { return }
        let toOffset = toIdx > fromIdx ? toIdx + 1 : toIdx
        tasks.move(fromOffsets: IndexSet(integer: fromIdx), toOffset: toOffset)
        let orderedIDs = tasks.map(\.id)
        Task { try? await store.saveTaskOrder(orderedIDs) }
    }

    func moveTaskToEnd(taskID: UUID) {
        guard let idx = tasks.firstIndex(where: { $0.id == taskID }) else { return }
        let task = tasks.remove(at: idx)
        tasks.append(task)
        let orderedIDs = tasks.map(\.id)
        Task { try? await store.saveTaskOrder(orderedIDs) }
    }

    func promptSummary() async throws -> String {
        if !tasks.isEmpty {
            return PromptContext.buildSummary(from: tasks)
        }
        return try await store.promptSummary()
    }
}

// MARK: - Legacy migration support (integer IDs → UUID)

private struct LegacySubSubtask: Decodable {
    let id: Int
    let description: String
    let status: TaskStatus
    let createdAt: Date

    func migrate() -> SubSubtask {
        SubSubtask(id: UUID(), description: description, status: status, createdAt: createdAt)
    }
}

private struct LegacySubtask: Decodable {
    let id: Int
    let description: String
    let status: TaskStatus
    let subsubtasks: [LegacySubSubtask]
    let createdAt: Date

    private enum CodingKeys: String, CodingKey {
        case id, description, status, subsubtasks, createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        description = try c.decode(String.self, forKey: .description)
        status = try c.decode(TaskStatus.self, forKey: .status)
        subsubtasks = try c.decodeIfPresent([LegacySubSubtask].self, forKey: .subsubtasks) ?? []
        createdAt = try c.decode(Date.self, forKey: .createdAt)
    }

    func migrate() -> Subtask {
        Subtask(id: UUID(), description: description, status: status,
                subsubtasks: subsubtasks.map { $0.migrate() }, createdAt: createdAt)
    }
}

private struct LegacyTodoTask: Decodable {
    let id: Int
    let description: String
    let status: TaskStatus
    let subtasks: [LegacySubtask]
    let createdAt: Date

    private enum CodingKeys: String, CodingKey {
        case id, description, status, subtasks, createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        description = try c.decode(String.self, forKey: .description)
        status = try c.decode(TaskStatus.self, forKey: .status)
        subtasks = try c.decodeIfPresent([LegacySubtask].self, forKey: .subtasks) ?? []
        createdAt = try c.decode(Date.self, forKey: .createdAt)
    }

    func migrate() -> TodoTask {
        TodoTask(id: UUID(), description: description, status: status,
                 subtasks: subtasks.map { $0.migrate() }, createdAt: createdAt)
    }
}

// MARK: - JSON Coding helpers

extension JSONDecoder {
    static let iso8601: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        let isoFull = ISO8601DateFormatter()
        isoFull.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoBasic = ISO8601DateFormatter()
        isoBasic.formatOptions = [.withInternetDateTime]
        d.dateDecodingStrategy = .custom { decoder in
            let str = try decoder.singleValueContainer().decode(String.self)
            if let date = isoFull.date(from: str) { return date }
            if let date = isoBasic.date(from: str) { return date }
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "Invalid date: \(str)")
            )
        }
        return d
    }()
}

extension JSONEncoder {
    static let iso8601Pretty: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.keyEncodingStrategy = .convertToSnakeCase
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()
}
