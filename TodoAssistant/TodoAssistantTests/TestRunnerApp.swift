import SwiftUI
import AppKit

// MARK: - App entry point

@main
struct TestRunnerApp: App {
    @NSApplicationDelegateAdaptor(TestRunnerDelegate.self) var appDelegate

    var body: some Scene {
        // Headless – no window, no menu bar icon.
        Settings { EmptyView() }
    }
}

// MARK: - Delegate

@MainActor
final class TestRunnerDelegate: NSObject, NSApplicationDelegate {

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.prohibited)

        Task {
            await runAllTests()
            NSApp.terminate(nil)
        }
    }

    // MARK: - Orchestration

    private func runAllTests() async {
        let args = parseArguments()

        let modelDisplay = args.models.isEmpty ? args.model : args.models.joined(separator: ", ")

        print("\n╔══════════════════════════════════════════════╗")
        print("║     Todo Assistant LLM Test Runner           ║")
        print("╠══════════════════════════════════════════════╣")
        print("║  Provider : \(args.provider.padding(toLength: 33, withPad: " ", startingAt: 0))║")
        print("║  Model(s) : \(modelDisplay.truncated(33).padding(toLength: 33, withPad: " ", startingAt: 0))║")
        if args.provider == "openai-compatible" {
            print("║  API Host : \(args.apiHost.truncated(33).padding(toLength: 33, withPad: " ", startingAt: 0))║")
        }
        print("║  Runs/test: \(String(args.runsPerTest).padding(toLength: 33, withPad: " ", startingAt: 0))║")
        print("╚══════════════════════════════════════════════╝\n")

        // Each entry: (display name, model name, factory)
        var providers: [(name: String, model: String, factory: (TodoStoreViewModel) -> ModelProvider)] = []

        switch args.provider {
        case "ollama":
            providers = [(
                name: "ollama",
                model: args.model,
                factory: { storeVM in
                    OllamaProvider(storeVM: storeVM, baseURL: args.ollamaURL, model: args.model)
                }
            )]

        case "apple":
            providers = [(
                name: "apple",
                model: "apple-intelligence",
                factory: { storeVM in FoundationModelProvider(storeVM: storeVM) }
            )]

        case "openai-compatible":
            let token    = args.apiToken
            let host     = args.apiHost
            let models   = args.effectiveModels
            providers = models.map { modelName in
                (
                    name: "openai-compatible",
                    model: modelName,
                    factory: { storeVM in
                        ChatGPTProvider(
                            storeVM: storeVM,
                            apiKey:  token,
                            model:   modelName,
                            baseURL: host,
                            kind:    .openAICompatible
                        )
                    }
                )
            }

        case "all":
            var list: [(name: String, model: String, factory: (TodoStoreViewModel) -> ModelProvider)] = [
                (
                    name: "ollama",
                    model: args.model,
                    factory: { storeVM in
                        OllamaProvider(storeVM: storeVM, baseURL: args.ollamaURL, model: args.model)
                    }
                ),
            ]
            // Apple Intelligence – only add if the model is actually available.
            let appleAvailable = await FoundationModelProvider(storeVM: TodoStoreViewModel(store: TodoStore(fileURL: URL(fileURLWithPath: "/dev/null")))).isAvailable
            if appleAvailable {
                list.append((
                    name: "apple",
                    model: "apple-intelligence",
                    factory: { storeVM in FoundationModelProvider(storeVM: storeVM) }
                ))
            } else {
                print("⚠️  Apple Intelligence unavailable on this device – skipping.\n")
            }
            providers = list

        default:
            print("❌  Unknown provider '\(args.provider)'. Use: ollama | apple | openai-compatible | all")
            return
        }

        let tests = TestSuite.allTests

        var allReports: [TestReport] = []

        for (provName, modelName, factory) in providers {
            print("\n▶ Running \(tests.count) tests with \(provName) [\(modelName)]…")

            let runner = TestRunner(
                providerFactory: factory,
                providerName:    provName,
                modelName:       modelName,
                runsPerTest:     args.runsPerTest
            )

            let report = await runner.run(tests: tests)
            allReports.append(report)

            // Print category summary
            print("\n─── \(provName) [\(modelName)] summary ───────────────────────────────")
            for category in TestCategory.allCases {
                if let rate = report.passRate(for: category) {
                    let bar = progressBar(rate)
                    print("  \(category.displayName.padding(toLength: 34, withPad: " ", startingAt: 0)) \(bar) \(Int((rate * 100).rounded()))%")
                }
            }
            print("  \("OVERALL".padding(toLength: 34, withPad: " ", startingAt: 0)) \(progressBar(report.overallPassRate)) \(Int((report.overallPassRate * 100).rounded()))%")

            let safeModel = modelName
                .replacingOccurrences(of: "/", with: "-")
                .replacingOccurrences(of: ":", with: "-")
            let slug = providers.count > 1 ? "\(provName)-\(safeModel)" : provName
            saveReport(report, providerSlug: slug)
        }

        // Generate a side-by-side comparison when more than one model was tested
        if allReports.count > 1 {
            saveComparisonReport(allReports)
        }
    }

    // MARK: - Report saving

    private func saveReport(_ report: TestReport, providerSlug: String) {
        let reportsDir = (ProcessInfo.processInfo.environment["TEST_REPORT_DIR"]
            .map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/TodoAssistant/test-reports"))

        try? FileManager.default.createDirectory(at: reportsDir, withIntermediateDirectories: true)

        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let stamp = fmt.string(from: report.timestamp)

        let mdURL   = reportsDir.appendingPathComponent("report-\(providerSlug)-\(stamp).md")
        let jsonURL = reportsDir.appendingPathComponent("report-\(providerSlug)-\(stamp).json")

        let markdown = ReportGenerator.generateMarkdown(report)
        try? markdown.write(to: mdURL, atomically: true, encoding: .utf8)

        if let jsonData = ReportGenerator.generateJSON(report) {
            try? jsonData.write(to: jsonURL, options: .atomic)
        }

        print("\n  📄 Markdown: \(mdURL.path)")
        print("  📊 JSON:     \(jsonURL.path)")
    }

    private func saveComparisonReport(_ reports: [TestReport]) {
        let reportsDir = (ProcessInfo.processInfo.environment["TEST_REPORT_DIR"]
            .map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/TodoAssistant/test-reports"))

        try? FileManager.default.createDirectory(at: reportsDir, withIntermediateDirectories: true)

        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let stamp = fmt.string(from: reports[0].timestamp)

        let mdURL   = reportsDir.appendingPathComponent("report-comparison-\(stamp).md")
        let jsonURL = reportsDir.appendingPathComponent("report-comparison-\(stamp).json")

        let markdown = ReportGenerator.generateComparisonMarkdown(reports)
        try? markdown.write(to: mdURL, atomically: true, encoding: .utf8)

        if let jsonData = ReportGenerator.generateComparisonJSON(reports) {
            try? jsonData.write(to: jsonURL, options: .atomic)
        }

        print("\n  📄 Comparison MD:   \(mdURL.path)")
        print("  📊 Comparison JSON: \(jsonURL.path)")
    }

    // MARK: - Argument parsing

    private func parseArguments() -> TestRunArguments {
        var args = TestRunArguments()
        let argv = ProcessInfo.processInfo.arguments

        var i = 1
        while i < argv.count {
            switch argv[i] {
            case "--provider":   i += 1; if i < argv.count { args.provider   = argv[i] }
            case "--model":      i += 1; if i < argv.count { args.model      = argv[i] }
            case "--models":     i += 1; if i < argv.count { args.models     = argv[i].split(separator: ",").map(String.init).filter { !$0.isEmpty } }
            case "--runs":       i += 1; if i < argv.count { args.runsPerTest = Int(argv[i]) ?? 3 }
            case "--ollama-url": i += 1; if i < argv.count { args.ollamaURL  = argv[i] }
            case "--api-token":  i += 1; if i < argv.count { args.apiToken   = argv[i] }
            case "--api-host":   i += 1; if i < argv.count { args.apiHost    = argv[i] }
            default: break
            }
            i += 1
        }

        // Environment variable overrides
        let env = ProcessInfo.processInfo.environment
        if let p = env["TEST_PROVIDER"]   { args.provider    = p }
        if let m = env["TEST_MODEL"]      { args.model       = m }
        if let ms = env["TEST_MODELS"], !ms.isEmpty {
            args.models = ms.split(separator: ",").map(String.init).filter { !$0.isEmpty }
        }
        if let r = env["TEST_RUNS"], let n = Int(r) { args.runsPerTest = n }
        if let u = env["TEST_OLLAMA_URL"] { args.ollamaURL   = u }
        if let t = env["TEST_API_TOKEN"]  { args.apiToken    = t }
        if let h = env["TEST_API_HOST"]   { args.apiHost     = h }

        return args
    }
}

// MARK: - Argument struct

struct TestRunArguments {
    var provider:    String   = "ollama"
    var model:       String   = "llama3.2"
    var models:      [String] = []
    var runsPerTest: Int      = 3
    var ollamaURL:   String   = "http://127.0.0.1:11434"
    var apiToken:    String   = ""
    var apiHost:     String   = "https://api.openai.com/v1"

    /// The resolved list of models to test (falls back to `model` when `models` is empty).
    var effectiveModels: [String] { models.isEmpty ? [model] : models }
}

// MARK: - Formatting helpers

private func progressBar(_ rate: Double, width: Int = 20) -> String {
    let filled = Int((rate * Double(width)).rounded())
    let bar    = String(repeating: "█", count: filled) + String(repeating: "░", count: width - filled)
    return "[\(bar)]"
}

private extension String {
    func truncated(_ maxLength: Int) -> String {
        count <= maxLength ? self : String(prefix(maxLength - 1)) + "…"
    }
}
