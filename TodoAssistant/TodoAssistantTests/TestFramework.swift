import Foundation

// MARK: - Test categories

enum TestCategory: String, CaseIterable, Sendable {
    case createWithSubtasks = "create_with_subtasks"
    case editTask           = "edit_task"
    case updateStatus       = "update_status"
    case multiEdit          = "multi_edit"
    case subSubtask         = "sub_subtask"
    case multiStage         = "multi_stage"

    var displayName: String {
        switch self {
        case .createWithSubtasks: return "Create Task with Subtasks"
        case .editTask:           return "Edit Task / Subtask"
        case .updateStatus:       return "Update Status"
        case .multiEdit:          return "Multi-Item Edit (one prompt)"
        case .subSubtask:         return "Sub-Sub-Tasks"
        case .multiStage:         return "Multi-Stage Prompting"
        }
    }
}

// MARK: - Validation

struct ValidationResult: Sendable {
    let passed: Bool
    let message: String

    static func pass(_ message: String = "All checks passed") -> ValidationResult {
        ValidationResult(passed: true, message: message)
    }

    static func fail(_ reason: String) -> ValidationResult {
        ValidationResult(passed: false, message: reason)
    }
}

// MARK: - Test case

/// A single end-to-end test: seed state → one or more prompts → validate resulting store.
struct LLMTestCase: @unchecked Sendable {
    let id: String
    let name: String
    let category: TestCategory
    /// Tasks written to a fresh temp store before the first prompt is sent.
    let seedTasks: [TodoTask]
    /// All prompts sent to the LLM in sequence; each reloads the store before the next.
    let prompts: [String]
    /// Given the final store state after all prompts, returns whether the test passed.
    let validate: ([TodoTask]) -> ValidationResult

    /// Convenience: the first prompt (used for backward-compat display in reports).
    var prompt: String { prompts.first ?? "" }

    init(
        id: String,
        name: String,
        category: TestCategory,
        seedTasks: [TodoTask] = [],
        prompt: String,
        additionalPrompts: [String] = [],
        validate: @escaping ([TodoTask]) -> ValidationResult
    ) {
        self.id         = id
        self.name       = name
        self.category   = category
        self.seedTasks  = seedTasks
        self.prompts    = [prompt] + additionalPrompts
        self.validate   = validate
    }
}

// MARK: - Run results

struct TestRunResult: Sendable {
    let passed: Bool
    let llmResponse: String
    let validationMessage: String
    let durationSeconds: Double
    /// Non-nil when the provider threw an error.
    let error: String?
}

struct AggregatedTestResult: Sendable {
    let testCase: LLMTestCase
    let runs: [TestRunResult]

    var passCount: Int  { runs.filter(\.passed).count }
    var passRate: Double { runs.isEmpty ? 0 : Double(passCount) / Double(runs.count) }
}

// MARK: - Full report

struct TestReport: Sendable {
    let timestamp: Date
    let providerName: String
    let modelName: String
    let runsPerTest: Int
    let results: [AggregatedTestResult]

    var totalRuns:   Int { results.reduce(0) { $0 + $1.runs.count } }
    var totalPassed: Int { results.reduce(0) { $0 + $1.passCount } }
    var overallPassRate: Double { totalRuns == 0 ? 0 : Double(totalPassed) / Double(totalRuns) }

    func passRate(for category: TestCategory) -> Double? {
        let subset = results.filter { $0.testCase.category == category }
        guard !subset.isEmpty else { return nil }
        let total  = subset.reduce(0) { $0 + $1.runs.count }
        let passed = subset.reduce(0) { $0 + $1.passCount }
        return total == 0 ? 0 : Double(passed) / Double(total)
    }
}
