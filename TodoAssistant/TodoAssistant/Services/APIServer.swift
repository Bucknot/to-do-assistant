import Foundation
import Network

/// Lightweight local HTTP server that exposes the todo tools as a REST API.
/// Listens on http://127.0.0.1:49200 by default (localhost only).
final class APIServer: @unchecked Sendable {

    static let defaultPort: UInt16 = 49200
    private static let tokenKeychainKey = "api-server-token"

    private let port: UInt16
    private let store: TodoStore
    private let storeVM: TodoStoreViewModel
    private let executor: ToolExecutor
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.todoassistant.api", qos: .userInitiated)
    private var token: String = ""

    // MARK: - Dependencies
    // storeVM is injected via init; APIServer does not use any .shared singleton.
    init(port: UInt16 = defaultPort, storeVM: TodoStoreViewModel) {
        self.port = port
        self.store = storeVM.store
        self.storeVM = storeVM
        self.executor = ToolExecutor(storeVM: storeVM)
    }

    // MARK: - Lifecycle

    func start() {
        // Load existing token or generate a new one and persist it
        let existing = KeychainStore.get(Self.tokenKeychainKey)
        if existing.isEmpty {
            let newToken = KeychainStore.generateRandomToken()
            KeychainStore.set(newToken, for: Self.tokenKeychainKey)
            token = newToken
        } else {
            token = existing
        }

        do {
            let params = NWParameters.tcp
            listener = try NWListener(using: params, on: NWEndpoint.Port(rawValue: port)!)
        } catch {
            FileLogger.shared.error("API server failed to start: \(error)", category: "API")
            return
        }

        listener?.newConnectionHandler = { [weak self] conn in
            self?.accept(conn)
        }

        listener?.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                FileLogger.shared.info("API server ready on http://127.0.0.1:\(self.port)", category: "API")
                self.writePortFile()
            case .failed(let err):
                FileLogger.shared.error("API server failed: \(err)", category: "API")
            default: break
            }
        }

        listener?.start(queue: queue)
    }

    func stop() {
        listener?.cancel()
        listener = nil
        removePortFile()
    }

    // MARK: - Port discovery file

    private static var portFileURL: URL {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory,
                                                        in: .userDomainMask).first else {
            fatalError("Application Support directory unavailable — cannot proceed.")
        }
        return appSupport.appendingPathComponent("TodoAssistant/api-port.txt")
    }

    private func writePortFile() {
        let content = "port=\(port)\ntoken=\(token)\n"
        do {
            try content.write(to: Self.portFileURL, atomically: true, encoding: .utf8)
        } catch {
            FileLogger.shared.error("Failed to write port file: \(error)", category: "API")
        }
    }

    private func removePortFile() {
        try? FileManager.default.removeItem(at: Self.portFileURL)
    }

    // MARK: - Connection handling

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        readHTTP(connection, buffer: Data())
    }

    private func readHTTP(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] chunk, _, isComplete, error in
            guard let self else { connection.cancel(); return }

            var buf = buffer
            if let chunk { buf.append(chunk) }

            if let request = Self.parseHTTP(buf) {
                Task {
                    let response = await self.route(request)
                    self.send(response, on: connection)
                }
            } else if isComplete || error != nil || buf.count > 1_048_576 {
                self.send(.error("Could not parse request", status: 400), on: connection)
            } else {
                self.readHTTP(connection, buffer: buf)
            }
        }
    }

    private func send(_ response: Response, on connection: NWConnection) {
        connection.send(content: response.serialize(), contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    // MARK: - HTTP request parsing

    private struct Request {
        let method: String
        let path: String
        let query: [String: String]
        let headers: [String: String]
        let body: Data?
    }

    /// Returns nil when data is incomplete (caller should keep reading).
    private static func parseHTTP(_ data: Data) -> Request? {
        let sep = Data([0x0D, 0x0A, 0x0D, 0x0A])
        guard let sepRange = data.range(of: sep) else { return nil }

        guard let headerStr = String(data: data[data.startIndex..<sepRange.lowerBound], encoding: .utf8) else { return nil }
        let lines = headerStr.components(separatedBy: "\r\n")
        guard !lines.isEmpty else { return nil }

        let reqParts = lines[0].split(separator: " ", maxSplits: 2)
        guard reqParts.count >= 2 else { return nil }

        let method = String(reqParts[0])
        let rawTarget = String(reqParts[1])
        let pathPart: String
        let queryPart: String?
        if let qIdx = rawTarget.firstIndex(of: "?") {
            pathPart = String(rawTarget[..<qIdx])
            queryPart = String(rawTarget[rawTarget.index(after: qIdx)...])
        } else {
            pathPart = rawTarget
            queryPart = nil
        }
        let path = pathPart
        let query = Self.parseQueryString(queryPart)

        var headers: [String: String] = [:]
        for line in lines.dropFirst() where !line.isEmpty {
            if let colon = line.firstIndex(of: ":") {
                headers[line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()] =
                    line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
        }

        let bodyStart = sepRange.upperBound
        let available = data[bodyStart...]

        if let cl = headers["content-length"].flatMap(Int.init), cl > 0 {
            guard available.count >= cl else { return nil }
            return Request(method: method, path: path, query: query, headers: headers, body: Data(available.prefix(cl)))
        }

        return Request(method: method, path: path, query: query, headers: headers, body: available.isEmpty ? nil : Data(available))
    }

    private static func parseQueryString(_ raw: String?) -> [String: String] {
        guard let raw, !raw.isEmpty else { return [:] }
        var out: [String: String] = [:]
        for pair in raw.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            guard let k = parts.first.map(String.init) else { continue }
            let key = k.removingPercentEncoding ?? k
            let val = parts.count > 1 ? String(parts[1]) : ""
            out[key] = val.removingPercentEncoding ?? val
        }
        return out
    }

    // MARK: - HTTP response

    private struct Response {
        let statusCode: Int
        let body: Data

        func serialize() -> Data {
            let reason: String
            switch statusCode {
            case 200: reason = "OK"
            case 201: reason = "Created"
            case 400: reason = "Bad Request"
            case 401: reason = "Unauthorized"
            case 404: reason = "Not Found"
            case 500: reason = "Internal Server Error"
            default: reason = "Unknown"
            }
            var header = "HTTP/1.1 \(statusCode) \(reason)\r\n"
            header += "Content-Type: application/json; charset=utf-8\r\n"
            header += "Content-Length: \(body.count)\r\n"
            header += "Access-Control-Allow-Origin: *\r\n"
            header += "Access-Control-Allow-Methods: GET, POST, PUT, PATCH, DELETE, OPTIONS\r\n"
            header += "Access-Control-Allow-Headers: Content-Type, Authorization\r\n"
            header += "Connection: close\r\n\r\n"
            var result = Data(header.utf8)
            result.append(body)
            return result
        }

        static func ok(_ extra: [String: Any] = [:]) -> Response {
            jsonResponse(200, base: ["ok": true], extra: extra)
        }

        static func created(_ extra: [String: Any] = [:]) -> Response {
            jsonResponse(201, base: ["ok": true], extra: extra)
        }

        static func error(_ msg: String, status: Int) -> Response {
            jsonResponse(status, base: ["ok": false, "error": msg])
        }

        static func unauthorized() -> Response {
            jsonResponse(401, base: ["ok": false, "error": "unauthorized"])
        }

        private static func jsonResponse(_ status: Int, base: [String: Any], extra: [String: Any] = [:]) -> Response {
            var dict = base
            for (k, v) in extra { dict[k] = v }
            let data = (try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys])) ?? Data()
            return Response(statusCode: status, body: data)
        }
    }

    // MARK: - Routing

    private func route(_ req: Request) async -> Response {
        if req.method == "OPTIONS" { return .ok() }

        // Health-check endpoint: unauthenticated so external tools can discover the server
        let segs = req.path
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .split(separator: "/")
            .map(String.init)

        if req.method == "GET" && segs.isEmpty {
            return .ok(["status": "ok", "service": "TodoAssistant"])
        }

        // All other endpoints require a valid Bearer token
        let authHeader = req.headers["authorization"] ?? ""
        let expectedBearer = "Bearer \(token)"
        guard authHeader == expectedBearer else {
            return .unauthorized()
        }

        let m = req.method

        do {
            // POST /execute
            if m == "POST" && segs == ["execute"] {
                return try await executeTool(req.body)
            }

            // GET /tasks
            if m == "GET" && segs == ["tasks"] {
                return try await listTasks()
            }

            // GET /tasks/search?q=...
            if m == "GET" && segs == ["tasks", "search"] {
                let q = req.query["q"] ?? ""
                return try await searchTasks(query: q)
            }

            // POST /tasks
            if m == "POST" && segs == ["tasks"] {
                return try await createTask(req.body)
            }

            // Batch task operations: /tasks/complete, /tasks/status, /tasks/delete
            if segs.count == 2 && segs[0] == "tasks" {
                if segs[1] == "complete" && m == "POST" {
                    return try await batchCompleteTasks(body: req.body)
                }
                if segs[1] == "status" && m == "PUT" {
                    return try await batchSetTaskStatus(body: req.body)
                }
                if segs[1] == "delete" && m == "POST" {
                    return try await batchDeleteTasks(body: req.body)
                }
            }

            guard segs.count >= 2, segs[0] == "tasks", let taskID = UUID(uuidString: segs[1]) else {
                return .error("Not found: \(m) \(req.path)", status: 404)
            }

            // /tasks/{id}/subtasks/...
            if segs.count >= 3 && segs[2] == "subtasks" {
                if segs.count == 3 && m == "POST" {
                    return try await addSubtask(taskID, body: req.body)
                }
                if segs.count >= 4, let subID = UUID(uuidString: segs[3]) {
                    // /tasks/{id}/subtasks/{subId}/subsubtasks/...
                    if segs.count >= 5 && segs[4] == "subsubtasks" {
                        if segs.count == 5 && m == "POST" {
                            return try await addSubSubtask(taskID: taskID, subtaskID: subID, body: req.body)
                        }
                        if segs.count >= 6, let ssubID = UUID(uuidString: segs[5]) {
                            if segs.count == 7 && segs[6] == "complete" && m == "POST" {
                                return try await completeSubSubtask(taskID: taskID, subtaskID: subID, subsubtaskID: ssubID)
                            }
                            if segs.count == 7 && segs[6] == "status" && m == "PUT" {
                                return try await setSubSubtaskStatus(taskID: taskID, subtaskID: subID, subsubtaskID: ssubID, body: req.body)
                            }
                            if segs.count == 6 && m == "PATCH" {
                                return try await updateSubSubtask(taskID: taskID, subtaskID: subID, subsubtaskID: ssubID, body: req.body)
                            }
                            if segs.count == 6 && m == "DELETE" {
                                return try await deleteSubSubtask(taskID: taskID, subtaskID: subID, subsubtaskID: ssubID)
                            }
                        }
                        // Batch sub-subtask operations
                        if segs.count == 6 {
                            if segs[5] == "complete" && m == "POST" {
                                return try await batchCompleteSubSubtasks(taskID: taskID, subtaskID: subID, body: req.body)
                            }
                            if segs[5] == "status" && m == "PUT" {
                                return try await batchSetSubSubtaskStatus(taskID: taskID, subtaskID: subID, body: req.body)
                            }
                            if segs[5] == "delete" && m == "POST" {
                                return try await batchDeleteSubSubtasks(taskID: taskID, subtaskID: subID, body: req.body)
                            }
                        }
                        return .error("Not found: \(m) \(req.path)", status: 404)
                    }

                    if segs.count == 5 && segs[4] == "complete" && m == "POST" {
                        return try await completeSubtask(taskID: taskID, subtaskID: subID)
                    }
                    if segs.count == 5 && segs[4] == "status" && m == "PUT" {
                        return try await setSubtaskStatus(taskID: taskID, subtaskID: subID, body: req.body)
                    }
                    if segs.count == 4 && m == "PATCH" {
                        return try await updateSubtask(taskID: taskID, subtaskID: subID, body: req.body)
                    }
                    if segs.count == 4 && m == "DELETE" {
                        return try await deleteSubtask(taskID: taskID, subtaskID: subID)
                    }
                }
                // Batch subtask operations: /tasks/{id}/subtasks/complete, status, delete
                if segs.count == 4 {
                    if segs[3] == "complete" && m == "POST" {
                        return try await batchCompleteSubtasks(taskID: taskID, body: req.body)
                    }
                    if segs[3] == "status" && m == "PUT" {
                        return try await batchSetSubtaskStatus(taskID: taskID, body: req.body)
                    }
                    if segs[3] == "delete" && m == "POST" {
                        return try await batchDeleteSubtasks(taskID: taskID, body: req.body)
                    }
                }
                return .error("Not found: \(m) \(req.path)", status: 404)
            }

            // /tasks/{id}/complete
            if segs.count == 3 && segs[2] == "complete" && m == "POST" {
                return try await completeTask(taskID)
            }

            // /tasks/{id}/status
            if segs.count == 3 && segs[2] == "status" && m == "PUT" {
                return try await setTaskStatus(taskID, body: req.body)
            }

            // /tasks/{id}
            if segs.count == 2 {
                if m == "PATCH" { return try await updateTask(taskID, body: req.body) }
                if m == "DELETE" { return try await deleteTask(taskID) }
            }

            return .error("Not found: \(m) \(req.path)", status: 404)
        } catch {
            return .error(error.localizedDescription, status: 500)
        }
    }

    // MARK: - Route handlers

    private func listTasks() async throws -> Response {
        let tasks = try await store.loadTasks()
        return .ok(["tasks": Self.jsonValue(tasks)])
    }

    private func searchTasks(query: String) async throws -> Response {
        let tasks = try await store.loadTasks()
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered: [TodoTask]
        if q.isEmpty {
            filtered = tasks
        } else {
            filtered = tasks.filter { task in
                task.description.lowercased().contains(q)
                    || task.subtasks.contains { sub in
                        sub.description.lowercased().contains(q)
                            || sub.subsubtasks.contains { $0.description.lowercased().contains(q) }
                    }
            }
        }
        return .ok(["tasks": Self.jsonValue(filtered), "query": query])
    }

    private func createTask(_ body: Data?) async throws -> Response {
        let json = Self.parseBody(body)

        // Batch: {"tasks": [{"description": "...", "subtasks": [...]}, ...]}
        if let taskDefs = json["tasks"] as? [[String: Any]], !taskDefs.isEmpty {
            var created: [Any] = []
            for def in taskDefs {
                guard let desc = def["description"] as? String, !desc.isEmpty else { continue }
                let task = try await storeVM.addTask(desc)
                if let subs = def["subtasks"] as? [String] {
                    for s in subs { try await storeVM.addSubtask(taskID: task.id, description: s) }
                }
                let fresh = try await store.loadTasks()
                if let result = fresh.first(where: { $0.id == task.id }) {
                    created.append(Self.jsonValue(result))
                }
            }
            return .created(["tasks": created])
        }

        // Single: {"description": "...", "subtasks": [...]}
        guard let desc = json["description"] as? String, !desc.isEmpty else {
            return .error("Required: description (string) or tasks (array)", status: 400)
        }
        let task = try await storeVM.addTask(desc)
        if let subs = json["subtasks"] as? [String] {
            for s in subs { try await storeVM.addSubtask(taskID: task.id, description: s) }
        }
        let fresh = try await store.loadTasks()
        let result = fresh.first { $0.id == task.id } ?? task
        return .created(["task": Self.jsonValue(result)])
    }

    private func completeTask(_ taskID: UUID) async throws -> Response {
        try await storeVM.completeTask(taskID: taskID)
        return .ok(["message": "Task completed"])
    }

    private func setTaskStatus(_ taskID: UUID, body: Data?) async throws -> Response {
        guard let status = Self.parseStatus(body) else {
            return .error("Required: status (pending | in_progress | completed)", status: 400)
        }
        try await storeVM.setTaskStatus(taskID: taskID, status: status)
        return .ok(["message": "Task status set to \(status.rawValue)"])
    }

    private func updateTask(_ taskID: UUID, body: Data?) async throws -> Response {
        let json = Self.parseBody(body)
        guard let desc = json["description"] as? String, !desc.isEmpty else {
            return .error("Required: description (string)", status: 400)
        }
        try await storeVM.updateTask(taskID: taskID, newDescription: desc)
        return .ok(["message": "Task updated"])
    }

    private func deleteTask(_ taskID: UUID) async throws -> Response {
        try await storeVM.deleteTask(taskID: taskID)
        return .ok(["message": "Task deleted"])
    }

    private func addSubtask(_ taskID: UUID, body: Data?) async throws -> Response {
        let json = Self.parseBody(body)

        // Batch: {"descriptions": ["subtask 1", "subtask 2"]}
        if let descs = json["descriptions"] as? [String], !descs.isEmpty {
            var subs: [Any] = []
            for desc in descs {
                let trimmed = desc.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                let sub = try await storeVM.addSubtask(taskID: taskID, description: trimmed)
                subs.append(Self.jsonValue(sub))
            }
            return .created(["subtasks": subs])
        }

        // Single: {"description": "subtask text"}
        guard let desc = json["description"] as? String, !desc.isEmpty else {
            return .error("Required: description (string) or descriptions (array)", status: 400)
        }
        let sub = try await storeVM.addSubtask(taskID: taskID, description: desc)
        return .created(["subtask": Self.jsonValue(sub)])
    }

    private func completeSubtask(taskID: UUID, subtaskID: UUID) async throws -> Response {
        let allDone = try await storeVM.completeSubtask(taskID: taskID, subtaskID: subtaskID)
        var dict: [String: Any] = ["message": "Subtask completed"]
        if allDone { dict["task_auto_completed"] = true }
        return .ok(dict)
    }

    private func setSubtaskStatus(taskID: UUID, subtaskID: UUID, body: Data?) async throws -> Response {
        guard let status = Self.parseStatus(body) else {
            return .error("Required: status (pending | in_progress | completed)", status: 400)
        }
        try await storeVM.setSubtaskStatus(taskID: taskID, subtaskID: subtaskID, status: status)
        return .ok(["message": "Subtask status set to \(status.rawValue)"])
    }

    private func updateSubtask(taskID: UUID, subtaskID: UUID, body: Data?) async throws -> Response {
        let json = Self.parseBody(body)
        guard let desc = json["description"] as? String, !desc.isEmpty else {
            return .error("Required: description (string)", status: 400)
        }
        try await storeVM.updateSubtask(taskID: taskID, subtaskID: subtaskID, newDescription: desc)
        return .ok(["message": "Subtask updated"])
    }

    private func deleteSubtask(taskID: UUID, subtaskID: UUID) async throws -> Response {
        try await storeVM.deleteSubtask(taskID: taskID, subtaskID: subtaskID)
        return .ok(["message": "Subtask deleted"])
    }

    // MARK: - Batch task handlers

    private func batchCompleteTasks(body: Data?) async throws -> Response {
        guard let ids = Self.parseUUIDArray(body, key: "task_ids") else {
            return .error("Required: task_ids (array of UUID strings)", status: 400)
        }
        var results: [[String: Any]] = []
        for id in ids {
            do {
                try await storeVM.completeTask(taskID: id)
                results.append(["task_id": id.uuidString, "ok": true])
            } catch {
                results.append(["task_id": id.uuidString, "ok": false, "error": error.localizedDescription])
            }
        }
        return .ok(["results": results])
    }

    private func batchSetTaskStatus(body: Data?) async throws -> Response {
        guard let ids = Self.parseUUIDArray(body, key: "task_ids") else {
            return .error("Required: task_ids (array of UUID strings)", status: 400)
        }
        guard let status = Self.parseStatus(body) else {
            return .error("Required: status (pending | in_progress | completed)", status: 400)
        }
        var results: [[String: Any]] = []
        for id in ids {
            do {
                try await storeVM.setTaskStatus(taskID: id, status: status)
                results.append(["task_id": id.uuidString, "ok": true])
            } catch {
                results.append(["task_id": id.uuidString, "ok": false, "error": error.localizedDescription])
            }
        }
        return .ok(["results": results])
    }

    private func batchDeleteTasks(body: Data?) async throws -> Response {
        guard let ids = Self.parseUUIDArray(body, key: "task_ids") else {
            return .error("Required: task_ids (array of UUID strings)", status: 400)
        }
        var results: [[String: Any]] = []
        for id in ids {
            do {
                try await storeVM.deleteTask(taskID: id)
                results.append(["task_id": id.uuidString, "ok": true])
            } catch {
                results.append(["task_id": id.uuidString, "ok": false, "error": error.localizedDescription])
            }
        }
        return .ok(["results": results])
    }

    // MARK: - Batch subtask handlers

    private func batchCompleteSubtasks(taskID: UUID, body: Data?) async throws -> Response {
        guard let ids = Self.parseUUIDArray(body, key: "subtask_ids") else {
            return .error("Required: subtask_ids (array of UUID strings)", status: 400)
        }
        var results: [[String: Any]] = []
        for id in ids {
            do {
                let allDone = try await storeVM.completeSubtask(taskID: taskID, subtaskID: id)
                var r: [String: Any] = ["subtask_id": id.uuidString, "ok": true]
                if allDone { r["task_auto_completed"] = true }
                results.append(r)
            } catch {
                results.append(["subtask_id": id.uuidString, "ok": false, "error": error.localizedDescription])
            }
        }
        return .ok(["results": results])
    }

    private func batchSetSubtaskStatus(taskID: UUID, body: Data?) async throws -> Response {
        guard let ids = Self.parseUUIDArray(body, key: "subtask_ids") else {
            return .error("Required: subtask_ids (array of UUID strings)", status: 400)
        }
        guard let status = Self.parseStatus(body) else {
            return .error("Required: status (pending | in_progress | completed)", status: 400)
        }
        var results: [[String: Any]] = []
        for id in ids {
            do {
                try await storeVM.setSubtaskStatus(taskID: taskID, subtaskID: id, status: status)
                results.append(["subtask_id": id.uuidString, "ok": true])
            } catch {
                results.append(["subtask_id": id.uuidString, "ok": false, "error": error.localizedDescription])
            }
        }
        return .ok(["results": results])
    }

    private func batchDeleteSubtasks(taskID: UUID, body: Data?) async throws -> Response {
        guard let ids = Self.parseUUIDArray(body, key: "subtask_ids") else {
            return .error("Required: subtask_ids (array of UUID strings)", status: 400)
        }
        var results: [[String: Any]] = []
        for id in ids {
            do {
                try await storeVM.deleteSubtask(taskID: taskID, subtaskID: id)
                results.append(["subtask_id": id.uuidString, "ok": true])
            } catch {
                results.append(["subtask_id": id.uuidString, "ok": false, "error": error.localizedDescription])
            }
        }
        return .ok(["results": results])
    }

    // MARK: - Sub-subtask handlers

    private func addSubSubtask(taskID: UUID, subtaskID: UUID, body: Data?) async throws -> Response {
        let json = Self.parseBody(body)

        if let descs = json["descriptions"] as? [String], !descs.isEmpty {
            var subs: [Any] = []
            for desc in descs {
                let trimmed = desc.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                let ss = try await storeVM.addSubSubtask(taskID: taskID, subtaskID: subtaskID, description: trimmed)
                subs.append(Self.jsonValue(ss))
            }
            return .created(["subsubtasks": subs])
        }

        guard let desc = json["description"] as? String, !desc.isEmpty else {
            return .error("Required: description (string) or descriptions (array)", status: 400)
        }
        let ss = try await storeVM.addSubSubtask(taskID: taskID, subtaskID: subtaskID, description: desc)
        return .created(["subsubtask": Self.jsonValue(ss)])
    }

    private func completeSubSubtask(taskID: UUID, subtaskID: UUID, subsubtaskID: UUID) async throws -> Response {
        let allDone = try await storeVM.completeSubSubtask(taskID: taskID, subtaskID: subtaskID, subsubtaskID: subsubtaskID)
        var dict: [String: Any] = ["message": "Sub-subtask completed"]
        if allDone { dict["subtask_auto_completed"] = true }
        return .ok(dict)
    }

    private func setSubSubtaskStatus(taskID: UUID, subtaskID: UUID, subsubtaskID: UUID, body: Data?) async throws -> Response {
        guard let status = Self.parseStatus(body) else {
            return .error("Required: status (pending | in_progress | completed)", status: 400)
        }
        try await storeVM.setSubSubtaskStatus(taskID: taskID, subtaskID: subtaskID, subsubtaskID: subsubtaskID, status: status)
        return .ok(["message": "Sub-subtask status set to \(status.rawValue)"])
    }

    private func updateSubSubtask(taskID: UUID, subtaskID: UUID, subsubtaskID: UUID, body: Data?) async throws -> Response {
        let json = Self.parseBody(body)
        guard let desc = json["description"] as? String, !desc.isEmpty else {
            return .error("Required: description (string)", status: 400)
        }
        try await storeVM.updateSubSubtask(taskID: taskID, subtaskID: subtaskID, subsubtaskID: subsubtaskID, newDescription: desc)
        return .ok(["message": "Sub-subtask updated"])
    }

    private func deleteSubSubtask(taskID: UUID, subtaskID: UUID, subsubtaskID: UUID) async throws -> Response {
        try await storeVM.deleteSubSubtask(taskID: taskID, subtaskID: subtaskID, subsubtaskID: subsubtaskID)
        return .ok(["message": "Sub-subtask deleted"])
    }

    // MARK: - Batch sub-subtask handlers

    private func batchCompleteSubSubtasks(taskID: UUID, subtaskID: UUID, body: Data?) async throws -> Response {
        guard let ids = Self.parseUUIDArray(body, key: "subsubtask_ids") else {
            return .error("Required: subsubtask_ids (array of UUID strings)", status: 400)
        }
        var results: [[String: Any]] = []
        for id in ids {
            do {
                let allDone = try await storeVM.completeSubSubtask(taskID: taskID, subtaskID: subtaskID, subsubtaskID: id)
                var r: [String: Any] = ["subsubtask_id": id.uuidString, "ok": true]
                if allDone { r["subtask_auto_completed"] = true }
                results.append(r)
            } catch {
                results.append(["subsubtask_id": id.uuidString, "ok": false, "error": error.localizedDescription])
            }
        }
        return .ok(["results": results])
    }

    private func batchSetSubSubtaskStatus(taskID: UUID, subtaskID: UUID, body: Data?) async throws -> Response {
        guard let ids = Self.parseUUIDArray(body, key: "subsubtask_ids") else {
            return .error("Required: subsubtask_ids (array of UUID strings)", status: 400)
        }
        guard let status = Self.parseStatus(body) else {
            return .error("Required: status (pending | in_progress | completed)", status: 400)
        }
        var results: [[String: Any]] = []
        for id in ids {
            do {
                try await storeVM.setSubSubtaskStatus(taskID: taskID, subtaskID: subtaskID, subsubtaskID: id, status: status)
                results.append(["subsubtask_id": id.uuidString, "ok": true])
            } catch {
                results.append(["subsubtask_id": id.uuidString, "ok": false, "error": error.localizedDescription])
            }
        }
        return .ok(["results": results])
    }

    private func batchDeleteSubSubtasks(taskID: UUID, subtaskID: UUID, body: Data?) async throws -> Response {
        guard let ids = Self.parseUUIDArray(body, key: "subsubtask_ids") else {
            return .error("Required: subsubtask_ids (array of UUID strings)", status: 400)
        }
        var results: [[String: Any]] = []
        for id in ids {
            do {
                try await storeVM.deleteSubSubtask(taskID: taskID, subtaskID: subtaskID, subsubtaskID: id)
                results.append(["subsubtask_id": id.uuidString, "ok": true])
            } catch {
                results.append(["subsubtask_id": id.uuidString, "ok": false, "error": error.localizedDescription])
            }
        }
        return .ok(["results": results])
    }

    private func executeTool(_ body: Data?) async throws -> Response {
        let json = Self.parseBody(body)
        guard let tool = json["tool"] as? String, !tool.isEmpty else {
            return .error("Required: tool (string)", status: 400)
        }
        let args = json["arguments"] as? [String: Any] ?? [:]
        let result = try await executor.execute(name: tool, arguments: args)
        return .ok(["result": result])
    }

    // MARK: - Helpers

    private static func parseBody(_ data: Data?) -> [String: Any] {
        guard let data, !data.isEmpty,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return obj
    }

    private static func parseStatus(_ body: Data?) -> TaskStatus? {
        guard let str = parseBody(body)["status"] as? String else { return nil }
        return TaskStatus(rawValue: str)
    }

    private static func parseUUIDArray(_ body: Data?, key: String) -> [UUID]? {
        let json = parseBody(body)
        guard let raw = json[key] as? [Any], !raw.isEmpty else { return nil }
        let uuids = raw.compactMap { $0 as? String }.compactMap { UUID(uuidString: $0) }
        guard uuids.count == raw.count else { return nil }
        return uuids
    }

    private static func jsonValue<T: Encodable>(_ value: T) -> Any {
        guard let data = try? JSONEncoder.iso8601Pretty.encode(value),
              let obj = try? JSONSerialization.jsonObject(with: data) else { return NSNull() }
        return obj
    }
}
