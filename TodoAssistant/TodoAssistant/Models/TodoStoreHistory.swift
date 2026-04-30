import Foundation

/// In-memory undo/redo stack for task mutations.
/// The stack is not persisted — it is cleared on app restart.
struct TodoStoreHistory {
    private var past:   [[TodoTask]] = []
    private var future: [[TodoTask]] = []
    private let maxDepth = 50

    mutating func record(_ snapshot: [TodoTask]) {
        past.append(snapshot)
        if past.count > maxDepth { past.removeFirst() }
        future.removeAll()
    }

    mutating func undo(current: [TodoTask]) -> [TodoTask]? {
        guard let previous = past.popLast() else { return nil }
        future.append(current)
        return previous
    }

    mutating func redo(current: [TodoTask]) -> [TodoTask]? {
        guard let next = future.popLast() else { return nil }
        past.append(current)
        return next
    }

    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }
}
