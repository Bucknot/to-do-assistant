import Foundation
import os

// MARK: - Log level

enum LogLevel: Int, Comparable, Sendable {
    case debug = 0, info = 1, warn = 2, error = 3

    static func < (lhs: LogLevel, rhs: LogLevel) -> Bool { lhs.rawValue < rhs.rawValue }

    var label: String {
        switch self {
        case .debug: return "DEBUG"
        case .info:  return "INFO"
        case .warn:  return "WARN"
        case .error: return "ERROR"
        }
    }
}

final class FileLogger: Sendable {
    static let shared = FileLogger()

    private let fileHandle: UnsafeSendableBox<FileHandle?>
    let logFileURL: URL

    // TODO: Future — allow runtime log level changes via a UserDefaults flag
    // (e.g., UserDefaults.standard.integer(forKey: "logLevel")) so that a
    // debug build installed on a device can be temporarily silenced without
    // recompiling. Read the value in log() each call rather than caching it.
    // Currently nonisolated(unsafe) because the value is set once at init
    // before any other thread can access the shared instance.
    nonisolated(unsafe) var minimumLevel: LogLevel = {
        #if DEBUG
        return .debug
        #else
        return .info
        #endif
    }()

    // Cached once at init — creating a DateFormatter is expensive and log() is called frequently.
    private let timestampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    /// Maximum total size (bytes) for the logs directory before oldest files are pruned.
    private static let maxLogDirBytes: Int = 50 * 1024 * 1024 // 50 MB

    private init() {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory,
                                                        in: .userDomainMask).first else {
            fatalError("Application Support directory unavailable — cannot proceed.")
        }
        let logsDir = appSupport.appendingPathComponent("TodoAssistant/logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)

        // Log rotation: remove log files older than 7 days.
        let sevenDaysAgo = Date(timeIntervalSinceNow: -7 * 24 * 3600)
        if let entries = try? FileManager.default.contentsOfDirectory(
            at: logsDir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: .skipsHiddenFiles
        ) {
            for entry in entries where entry.pathExtension == "log" {
                if let attrs = try? FileManager.default.attributesOfItem(atPath: entry.path),
                   let modified = attrs[.modificationDate] as? Date,
                   modified < sevenDaysAgo {
                    try? FileManager.default.removeItem(at: entry)
                }
            }
        }

        // Size cap: after time-based cleanup, delete oldest files until under 50 MB.
        FileLogger.enforceSizeCap(in: logsDir)

        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd"
        let filename = "todo-assistant-\(dateFormatter.string(from: Date())).log"
        let url = logsDir.appendingPathComponent(filename)
        self.logFileURL = url

        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }

        let handle = FileHandle(forWritingAtPath: url.path)
        handle?.seekToEndOfFile()
        self.fileHandle = UnsafeSendableBox(handle)

        log("========== Todo Assistant started (pid: \(ProcessInfo.processInfo.processIdentifier)) ==========", level: .info)
        log("macOS \(ProcessInfo.processInfo.operatingSystemVersionString)", level: .info)
        log("Log file: \(url.path)", level: .info)
    }

    // MARK: - Core log method

    func log(_ message: String, category: String = "App", level: LogLevel = .info) {
        guard level >= minimumLevel else { return }
        let timestamp = timestampFormatter.string(from: Date())
        let line = "[\(timestamp)] [\(level.label)] [\(category)] \(message)\n"

        if let data = line.data(using: .utf8) {
            fileHandle.value?.write(data)
        }
    }

    // MARK: - Convenience methods

    func debug(_ message: String, category: String = "App") {
        log(message, category: category, level: .debug)
    }

    func info(_ message: String, category: String = "App") {
        log(message, category: category, level: .info)
    }

    func warn(_ message: String, category: String = "App") {
        log(message, category: category, level: .warn)
    }

    func error(_ message: String, category: String = "App") {
        log(message, category: category, level: .error)
    }

    // MARK: - Size cap enforcement

    /// Deletes the oldest .log files in `directory` until the total size is under `maxLogDirBytes`.
    private static func enforceSizeCap(in directory: URL) {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
            options: .skipsHiddenFiles
        ) else { return }

        // Collect (file, modificationDate, size) for .log files only.
        var files: [(url: URL, modified: Date, size: Int)] = []
        for entry in entries where entry.pathExtension == "log" {
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: entry.path),
                  let modified = attrs[.modificationDate] as? Date,
                  let size = attrs[.size] as? Int else { continue }
            files.append((entry, modified, size))
        }

        let totalSize = files.reduce(0) { $0 + $1.size }
        guard totalSize > maxLogDirBytes else { return }

        // Sort oldest first; delete until under cap.
        files.sort { $0.modified < $1.modified }
        var remaining = totalSize
        for file in files {
            guard remaining > maxLogDirBytes else { break }
            try? FileManager.default.removeItem(at: file.url)
            remaining -= file.size
        }
    }

    static var logsDirectory: URL {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory,
                                                        in: .userDomainMask).first else {
            fatalError("Application Support directory unavailable — cannot proceed.")
        }
        return appSupport.appendingPathComponent("TodoAssistant/logs", isDirectory: true)
    }

    static var crashReportsDirectory: URL {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory,
                                                        in: .userDomainMask).first else {
            fatalError("Application Support directory unavailable — cannot proceed.")
        }
        return appSupport.appendingPathComponent("TodoAssistant/crash-reports", isDirectory: true)
    }

    static var dataDirectory: URL {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory,
                                                        in: .userDomainMask).first else {
            fatalError("Application Support directory unavailable — cannot proceed.")
        }
        return appSupport.appendingPathComponent("TodoAssistant", isDirectory: true)
    }
}

/// Wrapper to make a non-Sendable value usable in a Sendable context when we
/// guarantee thread safety externally.
/// UnsafeSendableBox is intentionally kept because FileHandle.write() serializes
/// on the OS level for append operations, making concurrent calls safe without a lock.
final class UnsafeSendableBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}
