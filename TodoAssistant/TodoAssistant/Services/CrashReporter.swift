// NOTE: MetricKit delivers diagnostic payloads approximately 24 hours after the
// crash event, not immediately. The crash-reports directory is a durable store
// that survives between app launches.
//
// Dependency: Phase 1 sandbox entitlement (com.apple.security.app-sandbox) is
// required; MetricKit is already included in the macOS sandbox without extra
// entitlements. If the app is ever run outside the sandbox this file still
// compiles and functions correctly.

#if canImport(MetricKit)
import MetricKit
import Foundation

@available(macOS 12, *)
final class CrashReporter: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    static let shared = CrashReporter()

    private let crashReportsDir: URL

    private override init() {
        guard let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {
            fatalError("Application Support directory unavailable — cannot proceed.")
        }
        let dir = appSupport.appendingPathComponent("TodoAssistant/crash-reports", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.crashReportsDir = dir
        super.init()
    }

    // MARK: - MXMetricManagerSubscriber

    // Metric payloads (performance data) are intentionally ignored.
    func didReceive(_ payloads: [MXMetricPayload]) {}

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads {
            guard let crashes = payload.crashDiagnostics, !crashes.isEmpty else { continue }

            let dateFormatter = DateFormatter()
            dateFormatter.dateFormat = "yyyy-MM-dd'T'HH-mm-ss"
            let dateString = dateFormatter.string(from: payload.timeStampBegin)
            let fileName = "crash-\(dateString).txt"
            let fileURL = crashReportsDir.appendingPathComponent(fileName)

            var lines: [String] = ["=== Crash Report ==="]
            lines.append("Period: \(payload.timeStampBegin) – \(payload.timeStampEnd)")
            lines.append("")

            for crash in crashes {
                lines.append("--- Crash Diagnostic ---")
                lines.append("Exception type:   \(crash.exceptionType?.stringValue ?? "unknown")")
                lines.append("Exception code:   \(crash.exceptionCode?.stringValue ?? "unknown")")
                lines.append("Signal:           \(crash.signal?.stringValue ?? "unknown")")
                if let terminationReason = crash.terminationReason {
                    lines.append("Termination reason: \(terminationReason)")
                }
                if let virtualMemoryRegion = crash.virtualMemoryRegionInfo {
                    lines.append("VM region info:   \(virtualMemoryRegion)")
                }
                lines.append("")
                lines.append("Call stack:")
                lines.append(crash.callStackTree.jsonRepresentation().description)
                lines.append("")
            }

            let report = lines.joined(separator: "\n")
            try? report.write(to: fileURL, atomically: true, encoding: .utf8)

            FileLogger.shared.info(
                "Crash report written: \(fileName) (\(crashes.count) crash(es))",
                category: "CrashReporter"
            )
        }
    }

    // MARK: - Registration

    /// Register with MetricKit. Call once from applicationDidFinishLaunching.
    static func register() {
        MXMetricManager.shared.add(shared)
        FileLogger.shared.info("CrashReporter registered with MetricKit", category: "CrashReporter")
    }
}
#endif
