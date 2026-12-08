import Foundation
import Combine

enum OllamaServerStatus: Equatable {
    case stopped
    case starting
    case running
    case pulling(String)
    case error(String)

    var label: String {
        switch self {
        case .stopped: return "Stopped"
        case .starting: return "Starting…"
        case .running: return "Running"
        case .pulling(let model): return "Pulling \(model)…"
        case .error(let msg): return "Error: \(msg)"
        }
    }
}

@MainActor
final class OllamaManager: ObservableObject {
    static let shared = OllamaManager()

    @Published private(set) var status: OllamaServerStatus = .stopped
    @Published private(set) var pullProgress: Double = 0
    @Published private(set) var availableModels: [String] = []

    private var serverProcess: Process?
    private var healthTimer: Timer?
    private var healthCheckAttempts = 0
    private let flog = FileLogger.shared

    private init() {}

    // MARK: - Binary discovery

    nonisolated private static func findOllamaBinary() -> String? {
        let candidates = [
            "/opt/homebrew/bin/ollama",
            "/usr/local/bin/ollama",
            "/usr/bin/ollama",
            "/Applications/Ollama.app/Contents/Resources/ollama",
            "\(NSHomeDirectory())/.local/bin/ollama",
            "\(NSHomeDirectory())/bin/ollama",
        ]
        for path in candidates {
            if FileManager.default.isExecutableFile(atPath: path) {
                return path
            }
        }
        let whichProcess = Process()
        let pipe = Pipe()
        whichProcess.executableURL = URL(fileURLWithPath: "/usr/bin/which")
        whichProcess.arguments = ["ollama"]
        whichProcess.standardOutput = pipe
        whichProcess.standardError = FileHandle.nullDevice
        do {
            try whichProcess.run()
            whichProcess.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let path = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let path, !path.isEmpty, FileManager.default.isExecutableFile(atPath: path) {
                return path
            }
        } catch {}
        return nil
    }

    var isInstalled: Bool {
        Self.findOllamaBinary() != nil
    }

    var isManagedRunning: Bool {
        serverProcess?.isRunning ?? false
    }

    // MARK: - Start server

    func start() {
        Task { await performStart() }
    }

    /// If something is already listening on 11434, use it instead of spawning a second `ollama serve`
    /// (second instance exits immediately with code 1 and confuses logs).
    private func performStart() async {
        guard serverProcess == nil || serverProcess?.isRunning == false else {
            flog.info("OllamaManager: server already running", category: "OllamaManager")
            return
        }
        if await checkReachable() {
            status = .running
            await refreshModels()
            flog.info("OllamaManager: using existing server on 127.0.0.1:11434 (skipped managed start)", category: "OllamaManager")
            return
        }
        guard let binary = Self.findOllamaBinary() else {
            status = .error("Ollama not found. Install from ollama.com")
            flog.info("OllamaManager: ollama binary not found", category: "OllamaManager")
            return
        }

        status = .starting
        flog.info("OllamaManager: starting server via \(binary)", category: "OllamaManager")

        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["serve"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.qualityOfService = .userInitiated

        process.terminationHandler = { [weak self] proc in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let code = proc.terminationStatus
                self.flog.info("OllamaManager: server exited with code \(code)", category: "OllamaManager")
                self.serverProcess = nil
                self.stopHealthCheck()
                if self.status != .stopped {
                    self.status = code == 0 ? .stopped : .error("Server exited (\(code))")
                }
            }
        }

        do {
            try process.run()
            serverProcess = process
            flog.info("OllamaManager: server process started (pid: \(process.processIdentifier))", category: "OllamaManager")
            startHealthCheck()
        } catch {
            status = .error("Failed to start: \(error.localizedDescription)")
            flog.info("OllamaManager: failed to start: \(error)", category: "OllamaManager")
        }
    }

    // MARK: - Stop server

    func stop() {
        guard let process = serverProcess, process.isRunning else {
            status = .stopped
            return
        }
        flog.info("OllamaManager: stopping server (pid: \(process.processIdentifier))", category: "OllamaManager")
        status = .stopped
        process.terminate()
        serverProcess = nil
        stopHealthCheck()
    }

    // MARK: - Health check (polls /api/tags until server responds)

    private func startHealthCheck() {
        stopHealthCheck()
        healthCheckAttempts = 0
        healthTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.healthCheckAttempts += 1
                let attempts = self.healthCheckAttempts
                let reachable = await self.checkReachable()
                if reachable {
                    self.healthTimer?.invalidate()
                    self.healthTimer = nil
                    self.status = .running
                    self.flog.info("OllamaManager: server is healthy", category: "OllamaManager")
                    await self.refreshModels()
                } else if attempts > 15 {
                    self.healthTimer?.invalidate()
                    self.healthTimer = nil
                    if self.status == .starting {
                        self.status = .error("Server did not become healthy in 15s")
                        self.flog.info("OllamaManager: health check timed out", category: "OllamaManager")
                    }
                }
            }
        }
    }

    private func stopHealthCheck() {
        healthTimer?.invalidate()
        healthTimer = nil
    }

    nonisolated private func checkReachable() async -> Bool {
        guard let url = URL(string: "http://127.0.0.1:11434/api/tags") else { return false }
        var req = URLRequest(url: url)
        req.timeoutInterval = 2
        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            return (resp as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return false
        }
    }

    /// Checks if an external Ollama server is already running (not managed by us).
    func checkExternalServer() async {
        let reachable = await checkReachable()
        if reachable && serverProcess == nil {
            status = .running
            await refreshModels()
        } else if !reachable && serverProcess == nil {
            status = .stopped
        }
    }

    // MARK: - Model management

    func refreshModels() async {
        guard let url = URL(string: "http://127.0.0.1:11434/api/tags") else { return }
        var req = URLRequest(url: url)
        req.timeoutInterval = 5
        do {
            let (data, _) = try await URLSession.shared.data(for: req)
            if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let models = json["models"] as? [[String: Any]] {
                availableModels = models.compactMap { $0["name"] as? String }.sorted()
            }
        } catch {
            flog.info("OllamaManager: failed to list models: \(error)", category: "OllamaManager")
        }
    }

    func pullModel(_ modelName: String) async {
        guard let url = URL(string: "http://127.0.0.1:11434/api/pull") else { return }
        status = .pulling(modelName)
        pullProgress = 0
        flog.info("OllamaManager: pulling model \(modelName)", category: "OllamaManager")

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["name": modelName])
        request.timeoutInterval = 600

        do {
            let (bytes, _) = try await URLSession.shared.bytes(for: request)
            for try await line in bytes.lines {
                guard let data = line.data(using: .utf8),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                if let total = json["total"] as? Double, total > 0,
                   let completed = json["completed"] as? Double {
                    pullProgress = completed / total
                }
                if let errMsg = json["error"] as? String {
                    status = .error("Pull failed: \(errMsg)")
                    flog.info("OllamaManager: pull error: \(errMsg)", category: "OllamaManager")
                    return
                }
            }
            status = .running
            pullProgress = 1.0
            flog.info("OllamaManager: model \(modelName) pulled successfully", category: "OllamaManager")
            await refreshModels()
        } catch {
            status = .error("Pull failed: \(error.localizedDescription)")
            flog.info("OllamaManager: pull failed: \(error)", category: "OllamaManager")
        }
    }
}
