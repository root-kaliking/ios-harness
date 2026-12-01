//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation

/// 一次请求的调试记录。敏感信息（API Key）在写入前即被脱敏，请求体完整保留便于排障。
struct DebugEntry: Identifiable, Codable, Sendable {
    let id: UUID
    let startedAt: Date
    var presetName: String
    var modelName: String
    var endpoint: String
    /// 请求方法 + URL（不含密钥，密钥放在 query 的情况也已脱敏）。
    var requestURL: String
    /// 脱敏后的请求头。
    var headers: [String: String]
    /// 请求体 JSON 原文（不含密钥）。
    var requestBody: String
    /// SSE 事件原文序列（逐条，可能很多）。
    var events: [String]
    /// HTTP 状态码；网络错误时为 nil。
    var statusCode: Int?
    /// 耗时（秒）。
    var duration: TimeInterval?
    /// 请求结束时状态：成功 / 失败 / 取消。
    var outcome: DebugOutcome
    /// 错误描述（若有）。
    var errorMessage: String?

    init(
        id: UUID = UUID(),
        startedAt: Date = Date(),
        presetName: String,
        modelName: String,
        endpoint: String,
        requestURL: String,
        headers: [String: String],
        requestBody: String
    ) {
        self.id = id
        self.startedAt = startedAt
        self.presetName = presetName
        self.modelName = modelName
        self.endpoint = endpoint
        self.requestURL = requestURL
        self.headers = headers
        self.requestBody = requestBody
        self.events = []
        self.statusCode = nil
        self.duration = nil
        self.outcome = .inFlight
        self.errorMessage = nil
    }

    /// 状态摘要用于列表行显示。
    var statusText: String {
        switch outcome {
        case .inFlight: return "进行中"
        case .success: return "成功"
        case .failed: return "失败"
        case .cancelled: return "已取消"
        }
    }
}

enum DebugOutcome: String, Codable, Sendable {
    case inFlight
    case success
    case failed
    case cancelled
}

/// 请求/响应调试日志服务。记录最近若干次请求的原始数据，供极客在应用内排障。
/// 仅保留内存 + 手动导出的文本，不上传；写入时即完成密钥脱敏。
@MainActor
final class DebugLogService: ObservableObject {
    static let shared = DebugLogService()

    /// 最多保留的记录条数，防止长会话无限增长。
    private static let capacity = 60
    /// 供 UI 文案展示的容量值。
    static let capacityForDisplay = capacity
    /// 单条记录最多保留的 SSE 事件数，避免超大流式响应撑爆内存。
    private static let maxEventsPerEntry = 400

    @Published private(set) var entries: [DebugEntry] = []
    /// 是否启用调试记录；默认开，用户可在设置里关以免占用内存。
    @Published var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey) }
    }

    private static let enabledKey = "ish.debug.enabled"

    private init() {
        self.isEnabled = UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true
    }

    // MARK: - 记录生命周期

    /// 请求开始时创建记录并入列，返回 id 供后续追加事件与结束标记。
    @discardableResult
    func begin(
        presetName: String,
        modelName: String,
        endpoint: String,
        request: URLRequest
    ) -> UUID? {
        guard isEnabled else { return nil }
        let entry = DebugEntry(
            presetName: presetName,
            modelName: modelName,
            endpoint: endpoint,
            requestURL: Self.sanitizedURL(request.url?.absoluteString ?? ""),
            headers: Self.sanitizedHeaders(request.allHTTPHeaderFields ?? [:]),
            requestBody: String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
        )
        entries.insert(entry, at: 0)
        if entries.count > Self.capacity {
            entries.removeLast(entries.count - Self.capacity)
        }
        return entry.id
    }

    /// 追加一条 SSE 事件原文。
    func appendEvent(_ raw: String, to id: UUID) {
        guard isEnabled, let index = index(of: id) else { return }
        if entries[index].events.count < Self.maxEventsPerEntry {
            entries[index].events.append(raw)
        }
    }

    /// 流结束或出错时收尾：记录状态码、耗时与结果。
    func finish(
        id: UUID,
        statusCode: Int?,
        duration: TimeInterval,
        outcome: DebugOutcome,
        errorMessage: String? = nil
    ) {
        guard isEnabled, let index = index(of: id) else { return }
        entries[index].statusCode = statusCode
        entries[index].duration = duration
        entries[index].outcome = outcome
        entries[index].errorMessage = errorMessage
    }

    func clear() {
        entries.removeAll()
    }

    /// 导出为纯文本，便于分享排障。注意正文可能含敏感对话内容，UI 需提示用户。
    func exportText() -> String {
        let formatter = ISO8601DateFormatter()
        var lines: [String] = [
            "ISH 请求调试记录",
            "导出时间: \(formatter.string(from: Date()))",
            "注意: 以下内容包含请求体与响应原文，可能涉及对话正文，分享前请自行确认。",
            ""
        ]
        for entry in entries {
            lines.append("===== \(entry.startedAt) \(entry.modelName) [\(entry.statusText)] =====")
            lines.append("预设: \(entry.presetName)")
            lines.append("地址: \(entry.requestURL)")
            if let code = entry.statusCode { lines.append("状态码: \(code)") }
            if let duration = entry.duration {
                lines.append(String(format: "耗时: %.2f 秒", duration))
            }
            if let error = entry.errorMessage { lines.append("错误: \(error)") }
            lines.append("请求头: \(entry.headers)")
            lines.append("请求体:")
            lines.append(entry.requestBody)
            lines.append("SSE 事件:")
            lines.append(contentsOf: entry.events)
            lines.append("")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    func exportedURL() -> URL? {
        let name = "ISH-debug-\(ISO8601DateFormatter().string(from: Date())).log"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try Data(exportText().utf8).write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    private func index(of id: UUID) -> Int? {
        entries.firstIndex { $0.id == id }
    }

    // MARK: - 脱敏

    /// 去掉 URL query 中常见密钥参数值（key/api_key/token 等）。
    private static func sanitizedURL(_ raw: String) -> String {
        guard let url = URL(string: raw),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let queryItems = components.queryItems else { return raw }
        let sensitive = ["key", "api_key", "apikey", "token", "access_token", "authorization"]
        components.queryItems = queryItems.map { item in
            sensitive.contains(item.name.lowercased())
                ? URLQueryItem(name: item.name, value: "***")
                : item
        }
        return components.string ?? raw
    }

    /// 认证头一律打码，其余保留便于排查自定义头问题。
    private static func sanitizedHeaders(_ headers: [String: String]) -> [String: String] {
        let masked = Set(["authorization", "x-api-key", "api-key", "proxy-authorization"])
        var result: [String: String] = [:]
        for (key, value) in headers {
            result[key] = masked.contains(key.lowercased()) ? "***" : value
        }
        return result
    }
}
