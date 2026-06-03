import Foundation

// MARK: - Test runner

/// Runs a suite of LLM test cases against a given provider, collecting results.
/// Each test gets its own isolated TodoStore backed by a temp file.
@MainActor
final class TestRunner {
    typealias ProviderFactory = (TodoStoreViewModel) -> ModelProvider

    let providerFactory: ProviderFactory
    let providerName: String
    let modelName: String
    let runsPerTest: Int

    init(
        providerFactory: @escaping ProviderFactory,
        providerName: String,
        modelName: String,
        runsPerTest: Int = 3
    ) {
        self.providerFactory = providerFactory
        self.providerName    = providerName
        self.modelName       = modelName
        self.runsPerTest     = runsPerTest
    }

    // MARK: - Run all tests

    func run(tests: [LLMTestCase]) async -> TestReport {
        var aggregated: [AggregatedTestResult] = []

        for testCase in tests {
            print("\n  [\(testCase.category.displayName)] \(testCase.name)")
            var runs: [TestRunResult] = []

            for runIndex in 0..<runsPerTest {
                print("    Run \(runIndex + 1)/\(runsPerTest)…", terminator: "")
                fflush(stdout)

                let result = await runSingle(testCase)
                runs.append(result)

                let icon     = result.passed ? "✅" : "❌"
                let duration = String(format: "%.1f", result.durationSeconds)
                print(" \(icon) \(duration)s — \(result.validationMessage)")

                if let err = result.error {
                    print("      ⚠️  Error: \(err)")
                }
            }

            aggregated.append(AggregatedTestResult(testCase: testCase, runs: runs))
        }

        return TestReport(
            timestamp:    Date(),
            providerName: providerName,
            modelName:    modelName,
            runsPerTest:  runsPerTest,
            results:      aggregated
        )
    }

    // MARK: - Single run

    private func runSingle(_ testCase: LLMTestCase) async -> TestRunResult {
        let start = Date()

        // ── Create an isolated store backed by a temp file ──────────────────
        let tmpURL = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("test-todos-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        do {
            // Seed the store with initial state if provided
            if !testCase.seedTasks.isEmpty {
                let data = try JSONEncoder.iso8601Pretty.encode(testCase.seedTasks)
                try data.write(to: tmpURL, options: .atomic)
            }

            let store   = TodoStore(fileURL: tmpURL)
            let storeVM = TodoStoreViewModel(store: store)
            await storeVM.reload()

            // ── Build a fresh provider bound to this store ───────────────────
            let provider    = providerFactory(storeVM)
            // ── Send prompt(s) sequentially ─────────────────────────────────
            var response = ""
            for prompt in testCase.prompts {
                let todoContext = try await store.promptSummary()
                response = try await provider.respond(to: prompt, todoContext: todoContext)
                await storeVM.reload()
            }
            let finalTasks = storeVM.tasks
            let validation = testCase.validate(finalTasks)

            return TestRunResult(
                passed:           validation.passed,
                llmResponse:      response,
                validationMessage: validation.message,
                durationSeconds:  Date().timeIntervalSince(start),
                error:            nil
            )

        } catch {
            return TestRunResult(
                passed:           false,
                llmResponse:      "",
                validationMessage: "Provider threw an error",
                durationSeconds:  Date().timeIntervalSince(start),
                error:            error.localizedDescription
            )
        }
    }
}
