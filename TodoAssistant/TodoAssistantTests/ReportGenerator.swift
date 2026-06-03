import Foundation

// MARK: - Report generator

enum ReportGenerator {

    // MARK: - Markdown

    static func generateMarkdown(_ report: TestReport) -> String {
        var lines: [String] = []
        let fmt = DateFormatter()
        fmt.dateStyle = .medium
        fmt.timeStyle = .short

        lines.append("# Todo Assistant LLM Test Report")
        lines.append("")
        lines.append("| | |")
        lines.append("|---|---|")
        lines.append("| **Date** | \(fmt.string(from: report.timestamp)) |")
        lines.append("| **Provider** | \(report.providerName) |")
        lines.append("| **Model** | \(report.modelName) |")
        lines.append("| **Runs per test** | \(report.runsPerTest) |")
        lines.append("| **Overall pass rate** | \(pct(report.overallPassRate)) (\(report.totalPassed)/\(report.totalRuns)) |")
        lines.append("")

        // ── Category summary ───────────────────────────────────────────────
        lines.append("## Summary by Category")
        lines.append("")
        lines.append("| Category | Pass rate | Passed | Total |")
        lines.append("|---|---|---|---|")

        for category in TestCategory.allCases {
            if let rate = report.passRate(for: category) {
                let subset  = report.results.filter { $0.testCase.category == category }
                let total   = subset.reduce(0) { $0 + $1.runs.count }
                let passed  = subset.reduce(0) { $0 + $1.passCount }
                let health  = healthEmoji(rate)
                lines.append("| \(health) \(category.displayName) | \(pct(rate)) | \(passed) | \(total) |")
            }
        }
        lines.append("")

        // ── Per-test detail ────────────────────────────────────────────────
        lines.append("## Test Details")
        lines.append("")

        for category in TestCategory.allCases {
            let subset = report.results.filter { $0.testCase.category == category }
            guard !subset.isEmpty else { continue }

            lines.append("### \(category.displayName)")
            lines.append("")

            for result in subset {
                let icon = healthEmoji(result.passRate)
                lines.append("#### \(icon) \(result.testCase.name) — \(pct(result.passRate))")
                lines.append("")
                if result.testCase.prompts.count == 1 {
                    lines.append("**Prompt:** `\(result.testCase.prompt)`")
                } else {
                    let steps = result.testCase.prompts.enumerated()
                        .map { "Step \($0.offset + 1): `\($0.element)`" }
                        .joined(separator: "  \n")
                    lines.append("**Prompts:**  \n\(steps)")
                }
                lines.append("")
                lines.append("| Run | Result | Duration | Detail |")
                lines.append("|---|---|---|---|")

                for (idx, run) in result.runs.enumerated() {
                    let status   = run.passed ? "✅ Pass" : "❌ Fail"
                    let duration = String(format: "%.1fs", run.durationSeconds)
                    var detail   = run.validationMessage
                    if let err = run.error { detail = "Error: \(err)" }
                    lines.append("| \(idx + 1) | \(status) | \(duration) | \(detail) |")
                }
                lines.append("")

                // Show the last LLM response for context
                if let lastRun = result.runs.last, !lastRun.llmResponse.isEmpty {
                    lines.append("<details><summary>Last LLM response</summary>")
                    lines.append("")
                    lines.append("```")
                    lines.append(lastRun.llmResponse)
                    lines.append("```")
                    lines.append("")
                    lines.append("</details>")
                    lines.append("")
                }
            }
        }

        return lines.joined(separator: "\n")
    }

    // MARK: - Comparison (multi-model)

    /// Generates a side-by-side comparison report for results from multiple models.
    static func generateComparisonMarkdown(_ reports: [TestReport]) -> String {
        guard !reports.isEmpty else { return "" }

        var lines: [String] = []
        let fmt = DateFormatter()
        fmt.dateStyle = .medium
        fmt.timeStyle = .short

        lines.append("# Model Comparison Report")
        lines.append("")
        lines.append("| | |")
        lines.append("|---|---|")
        lines.append("| **Date** | \(fmt.string(from: reports[0].timestamp)) |")
        lines.append("| **Provider** | \(reports[0].providerName) |")
        lines.append("| **Runs per test** | \(reports[0].runsPerTest) |")
        lines.append("| **Models compared** | \(reports.count) |")
        lines.append("")

        // ── Overall results ────────────────────────────────────────────────
        lines.append("## Overall Results")
        lines.append("")
        lines.append("| Model | Pass Rate | Passed | Total |")
        lines.append("|---|---|---|---|")
        for report in reports {
            let emoji = healthEmoji(report.overallPassRate)
            lines.append("| \(emoji) `\(report.modelName)` | \(pct(report.overallPassRate)) | \(report.totalPassed) | \(report.totalRuns) |")
        }
        lines.append("")

        // ── Category comparison ────────────────────────────────────────────
        lines.append("## Category Comparison")
        lines.append("")
        let modelHeaders = reports.map { "`\($0.modelName)`" }.joined(separator: " | ")
        lines.append("| Category | \(modelHeaders) |")
        lines.append("|---|" + String(repeating: "---|", count: reports.count))

        for category in TestCategory.allCases {
            var row = "| \(category.displayName) |"
            for report in reports {
                if let rate = report.passRate(for: category) {
                    let subset = report.results.filter { $0.testCase.category == category }
                    let total  = subset.reduce(0) { $0 + $1.runs.count }
                    let passed = subset.reduce(0) { $0 + $1.passCount }
                    row += " \(healthEmoji(rate)) \(pct(rate)) (\(passed)/\(total)) |"
                } else {
                    row += " — |"
                }
            }
            lines.append(row)
        }
        lines.append("")

        // ── Test-by-test comparison ────────────────────────────────────────
        lines.append("## Test-by-Test Comparison")
        lines.append("")
        lines.append("| Test | Category | \(modelHeaders) |")
        lines.append("|---|---|" + String(repeating: "---|", count: reports.count))

        for aggResult in reports[0].results {
            var row = "| \(aggResult.testCase.name) | \(aggResult.testCase.category.displayName) |"
            for report in reports {
                if let match = report.results.first(where: { $0.testCase.id == aggResult.testCase.id }) {
                    row += " \(healthEmoji(match.passRate)) \(match.passCount)/\(match.runs.count) |"
                } else {
                    row += " — |"
                }
            }
            lines.append(row)
        }
        lines.append("")

        // ── Winner by category ─────────────────────────────────────────────
        lines.append("## Winner by Category")
        lines.append("")
        lines.append("| Category | Best Model | Pass Rate |")
        lines.append("|---|---|---|")
        for category in TestCategory.allCases {
            let rates = reports.compactMap { report -> (String, Double)? in
                guard let rate = report.passRate(for: category) else { return nil }
                return (report.modelName, rate)
            }
            if let best = rates.max(by: { $0.1 < $1.1 }) {
                lines.append("| \(category.displayName) | `\(best.0)` | \(pct(best.1)) |")
            }
        }
        lines.append("")

        return lines.joined(separator: "\n")
    }

    // MARK: - JSON

    static func generateComparisonJSON(_ reports: [TestReport]) -> Data? {
        let isoFmt = ISO8601DateFormatter()
        let arr: [[String: Any]] = reports.compactMap { report -> [String: Any]? in
            buildJSONObject(report, isoFmt: isoFmt)
        }
        return try? JSONSerialization.data(withJSONObject: arr, options: [.prettyPrinted, .sortedKeys])
    }

    static func generateJSON(_ report: TestReport) -> Data? {
        guard let obj = buildJSONObject(report, isoFmt: ISO8601DateFormatter()) else { return nil }
        return try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
    }

    private static func buildJSONObject(_ report: TestReport, isoFmt: ISO8601DateFormatter) -> [String: Any]? {
        var obj: [String: Any] = [
            "timestamp":        isoFmt.string(from: report.timestamp),
            "provider":         report.providerName,
            "model":            report.modelName,
            "runs_per_test":    report.runsPerTest,
            "overall_pass_rate": report.overallPassRate,
            "total_passed":     report.totalPassed,
            "total_runs":       report.totalRuns,
        ]

        var categoryRates: [String: Double] = [:]
        for category in TestCategory.allCases {
            if let rate = report.passRate(for: category) {
                categoryRates[category.rawValue] = rate
            }
        }
        obj["category_pass_rates"] = categoryRates

        var testsArr: [[String: Any]] = []
        for agg in report.results {
            var runsArr: [[String: Any]] = []
            for run in agg.runs {
                runsArr.append([
                    "passed":             run.passed,
                    "duration_seconds":   run.durationSeconds,
                    "validation_message": run.validationMessage,
                    "error":              run.error as Any,
                ])
            }
            testsArr.append([
                "id":        agg.testCase.id,
                "name":      agg.testCase.name,
                "category":  agg.testCase.category.rawValue,
                "prompts":   agg.testCase.prompts,
                "pass_rate": agg.passRate,
                "runs":      runsArr,
            ])
        }
        obj["tests"] = testsArr

        return obj
    }

    // MARK: - Helpers

    private static func pct(_ rate: Double) -> String {
        "\(Int((rate * 100).rounded()))%"
    }

    private static func healthEmoji(_ rate: Double) -> String {
        switch rate {
        case 1.0:        return "🟢"
        case 0.5..<1.0:  return "🟡"
        default:         return "🔴"
        }
    }
}
