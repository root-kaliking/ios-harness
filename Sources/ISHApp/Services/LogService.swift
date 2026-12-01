//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation

/// 日志级别。仅用于本地诊断与导出，不上传。
enum LogLevel: String, CaseIterable, Sendable {
    case debug = "DEBUG"
    case info = "INFO "
    case warning = "WARN "
    case error = "ERROR"

    var symbol: String {
        switch self {
        case .debug: return "•"
        case .info: return "i"
        case .warning: return "!"
        case .error: return "×"
        }
    }
}

/// 单条内存日志（UI 列表展示用）。落盘为纯文本，便于直接导出分享。
struct LogEntry: Identifiable, Hashable, Sendable {
    let id: UUID
    let timestamp: Date
    let level: LogLevel
    let subsystem: String
    let message: String
}

/// 应用日志服务：分级、内存环形缓冲 + 落盘为纯文本。
/// 刻意不记录消息正文与 API 密钥，只记录事件元信息，保护本地隐私。
final class LogService {
    static let shared = LogService()

    /// 内存保留的最新条数（UI 即时展示用；磁盘保留更久）。
    private static let memoryCapacity = 1200
    /// 磁盘日志上限，超过后保留后半段，避免无限增长。
    private static let diskByteLimit = 2_000_000

    private let lock = NSLock()
    private var entries: [LogEntry] = []
    private let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    private init() {}

    // MARK: - 写入

    func debug(_ message: String, subsystem: String = "ISH") {
        log(.debug, message, subsystem: subsystem)
    }

    func info(_ message: String, subsystem: String = "ISH") {
        log(.info, message, subsystem: subsystem)
    }

    func warning(_ message: String, subsystem: String = "ISH") {
        log(.warning, message, subsystem: subsystem)
    }

    func error(_ message: String, subsystem: String = "ISH") {
        log(.error, message, subsystem: subsystem)
    }

    func log(_ level: LogLevel, _ message: String, subsystem: String = "ISH") {
        let entry = LogEntry(
            id: UUID(), timestamp: Date(), level: level,
            subsystem: subsystem, message: message
        )
        let line = "\(dateFormatter.string(from: entry.timestamp)) [\(level.rawValue)] \(subsystem): \(message)"
        lock.lock()
        entries.append(entry)
        if entries.count > Self.memoryCapacity {
            entries.removeFirst(entries.count - Self.memoryCapacity)
        }
        lock.unlock()
        Self.appendLine(line, to: Self.appLogURL)
    }

    // MARK: - 读取

    /// 内存中的最新日志（倒序，最新在前）。
    func recentEntries() -> [LogEntry] {
        lock.lock()
        defer { lock.unlock() }
        return entries.reversed()
    }

    /// 崩溃报告正文（追加式纯文本）。
    func crashText() -> String {
        Self.readText(Self.crashLogURL)
    }

    /// 完整导出文本：元信息 + 应用日志 + 崩溃报告。
    func exportText() -> String {
        let now = dateFormatter.string(from: Date())
        var parts = [
            "ISH 诊断日志",
            "导出时间: \(now)",
            "说明: 日志仅含事件元信息，不含会话正文与 API 密钥。",
            "",
            "===== 应用日志 =====",
            Self.readText(Self.appLogURL).trimmingCharacters(in: .whitespacesAndNewlines),
            "",
            "===== 崩溃报告 =====",
            Self.readText(Self.crashLogURL).trimmingCharacters(in: .whitespacesAndNewlines)
        ]
        return parts.joined(separator: "\n") + "\n"
    }

    func exportedLogURL() -> URL? {
        let formatter = ISO8601DateFormatter()
        let name = "ISH-diagnostics-\(formatter.string(from: Date())).log"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try exportText().write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }

    func hasLogs() -> Bool {
        !Self.readText(Self.appLogURL).isEmpty || !Self.readText(Self.crashLogURL).isEmpty
    }

    // MARK: - 清理

    func clearLogs() { Self.truncate(Self.appLogURL) }

    func clearCrashes() { Self.truncate(Self.crashLogURL) }

    func clearAll() {
        lock.lock()
        entries.removeAll()
        lock.unlock()
        Self.truncate(Self.appLogURL)
        Self.truncate(Self.crashLogURL)
        info("诊断日志已清空", subsystem: "Diagnostics")
    }

    // MARK: - 文件辅助

    static let logsDirectory: URL? = {
        let fm = FileManager.default
        guard let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let dir = base.appendingPathComponent("ISH/Logs", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static let appLogURL: URL? = logsDirectory?.appendingPathComponent("app.log")
    static let crashLogURL: URL? = logsDirectory?.appendingPathComponent("crashes.log")

    /// 追加一行，超过上限时保留文件后半段。
    static func appendLine(_ line: String, to url: URL?) {
        guard let url else { return }
        let fm = FileManager.default
        if let attrs = try? fm.attributesOfItem(atPath: url.path),
           let size = attrs[.size] as? NSNumber,
           size.int64Value > diskByteLimit,
           let data = try? Data(contentsOf: url) {
            let keep = Data(data.suffix(diskByteLimit / 2))
            try? keep.write(to: url, options: .atomic)
        }
        let payload = Data((line + "\n").utf8)
        guard let handle = try? FileHandle(forWritingTo: url) else {
            try? payload.write(to: url, options: .atomic)
            return
        }
        defer { try? handle.close() }
        handle.seekToEndOfFile()
        try? handle.write(contentsOf: payload)
    }

    static func readText(_ url: URL?) -> String {
        guard let url, let data = try? Data(contentsOf: url) else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    static func truncate(_ url: URL?) {
        guard let url else { return }
        try? Data().write(to: url, options: .atomic)
    }
}
