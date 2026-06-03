import Foundation

/// Shapes todo-list text injected into LLM prompts.
///
/// Per turn we send only *active* tasks. Tasks whose text overlaps the user's
/// message are expanded with their subtask / sub-subtask detail (up to `maxExpanded`);
/// everything else is a single title line. Completed tasks collapse to a count.
enum PromptContext {

    /// Max number of tasks expanded to full subtask detail in one turn.
    static let maxExpanded = 8

    private static let stopWords: Set<String> = [
        "the", "a", "an", "to", "with", "and", "or", "for", "in", "on",
        "at", "by", "of", "is", "it", "be", "do", "has", "was", "not",
        "i", "am", "im", "my", "me", "we", "you", "this", "that",
    ]

    private enum Detail { case compact, full }

    // MARK: - Public API

    /// Returns true when the context carries no actionable (active) tasks.
    static func isEmptyContext(_ context: String) -> Bool {
        context == "No tasks." || context.hasPrefix("No active tasks")
    }

    /// Builds the per-turn task context for the given user message.
    static func contextForPrompt(userPrompt: String, tasks: [TodoTask]) -> String {
        let active = tasks.filter { $0.status != .completed }
        let completedCount = tasks.count - active.count

        if active.isEmpty {
            return completedCount > 0
                ? "No active tasks. (\(completedCount) completed)"
                : "No tasks."
        }

        let kw = keywords(from: userPrompt)
        // Always expand in-progress tasks — user saying "done"/"all done" refers to
        // the active item and needs subtask IDs without a searchTasks round-trip.
        let inProgressIDs = Set(active.filter { $0.status == .inProgress }.map { $0.id })
        let expandedIDs: Set<UUID>
        if kw.isEmpty {
            expandedIDs = inProgressIDs
        } else {
            let relevanceExpanded = Set(
                active
                    .map { ($0.id, relevanceScore(task: $0, keywords: kw)) }
                    .filter { $0.1 > 0 }
                    .sorted { $0.1 > $1.1 }
                    .prefix(maxExpanded)
                    .map { $0.0 }
            )
            expandedIDs = inProgressIDs.union(relevanceExpanded)
        }

        var lines: [String] = []
        for t in active {
            lines += renderTask(t, detail: expandedIDs.contains(t.id) ? .full : .compact)
        }
        if completedCount > 0 {
            lines.append("(+\(completedCount) completed, hidden)")
        }
        return lines.joined(separator: "\n")
    }

    /// Keyword-filtered search result for the `searchTasks` tool.
    /// Returns relevance-filtered, full-detail context for matching active tasks.
    /// Empty query returns nil (caller should reject with error message).
    static func searchTasksContext(query: String, tasks: [TodoTask], maxResults: Int = maxExpanded) -> String? {
        let kw = keywords(from: query)
        guard !kw.isEmpty else { return nil }

        let active = tasks.filter { $0.status != .completed }
        let matches = active
            .map { ($0, relevanceScore(task: $0, keywords: kw)) }
            .filter { $0.1 > 0 }
            .sorted { $0.1 > $1.1 }
            .prefix(maxResults)
            .map { $0.0 }

        if matches.isEmpty {
            return "No tasks matched '\(query)'. Try different keywords or check CURRENT TASKS."
        }

        var lines: [String] = []
        for t in matches {
            lines += renderTask(t, detail: .full)
        }
        return lines.joined(separator: "\n")
    }

    /// Full, unfiltered list — used by the `getStatus` tool and any "show everything" path.
    static func buildSummary(from tasks: [TodoTask]) -> String {
        if tasks.isEmpty { return "No tasks." }
        var lines: [String] = []
        for t in tasks {
            let shortTaskID = String(t.id.uuidString.prefix(8))
            let progress = t.subtasks.isEmpty
                ? ""
                : " (\(t.subtasks.filter { $0.status == .completed }.count)/\(t.subtasks.count) done)"
            lines.append("(taskID=\(shortTaskID)) \(t.description) [\(t.status.rawValue)]\(progress)")
            for s in t.subtasks {
                let shortSubID = String(s.id.uuidString.prefix(8))
                let subProgress = s.subsubtasks.isEmpty
                    ? ""
                    : " (\(s.subsubtasks.filter { $0.status == .completed }.count)/\(s.subsubtasks.count) done)"
                lines.append("  (taskID=\(shortTaskID), subtaskID=\(shortSubID)) \(s.description) [\(s.status.rawValue)]\(subProgress)")
                for ss in s.subsubtasks {
                    let shortSsubID = String(ss.id.uuidString.prefix(8))
                    lines.append("    (taskID=\(shortTaskID), subtaskID=\(shortSubID), subsubtaskID=\(shortSsubID)) \(ss.description) [\(ss.status.rawValue)]")
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Internals (exposed for unit tests)

    static func keywords(from prompt: String) -> Set<String> {
        let tokens = prompt.lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
            .filter { $0.count >= 2 && !stopWords.contains($0) }
        return Set(tokens)
    }

    static func relevanceScore(task: TodoTask, keywords: Set<String>) -> Int {
        var haystack = task.description.lowercased()
        for s in task.subtasks {
            haystack += " " + s.description.lowercased()
            for ss in s.subsubtasks {
                haystack += " " + ss.description.lowercased()
            }
        }
        return keywords.reduce(0) { $0 + (haystack.contains($1) ? 1 : 0) }
    }

    // MARK: - Rendering

    private static func renderTask(_ t: TodoTask, detail: Detail) -> [String] {
        let id = String(t.id.uuidString.prefix(8))
        let progress = t.subtasks.isEmpty
            ? ""
            : " (\(t.subtasks.filter { $0.status == .completed }.count)/\(t.subtasks.count))"
        var lines = ["\(symbol(t.status)) (taskID=\(id)) \(t.description)\(progress)"]
        guard detail == .full else { return lines }

        for s in t.subtasks where s.status != .completed {
            let sid = String(s.id.uuidString.prefix(8))
            let sProgress = s.subsubtasks.isEmpty
                ? ""
                : " (\(s.subsubtasks.filter { $0.status == .completed }.count)/\(s.subsubtasks.count))"
            lines.append("  \(symbol(s.status)) (taskID=\(id), subtaskID=\(sid)) \(s.description)\(sProgress)")
            for ss in s.subsubtasks where ss.status != .completed {
                let ssid = String(ss.id.uuidString.prefix(8))
                lines.append("    \(symbol(ss.status)) (taskID=\(id), subtaskID=\(sid), subsubtaskID=\(ssid)) \(ss.description)")
            }
        }
        return lines
    }

    private static func symbol(_ status: TaskStatus) -> String {
        switch status {
        case .open: return "⬜"
        case .inProgress: return "🟡"
        case .completed: return "✅"
        }
    }
}
