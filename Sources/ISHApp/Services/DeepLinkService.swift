//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation

/// 外部传入的分享内容：文本 + 可选链接，来自 URL Scheme 或 Share Extension。
/// 统一成一种结构，便于新会话草稿消费。
struct SharedPayload: Identifiable, Codable, Sendable {
    let id: UUID
    var text: String
    var sourceURL: String?
    var sourceApp: String?
    var receivedAt: Date

    init(
        id: UUID = UUID(),
        text: String,
        sourceURL: String? = nil,
        sourceApp: String? = nil,
        receivedAt: Date = Date()
    ) {
        self.id = id
        self.text = text
        self.sourceURL = sourceURL
        self.sourceApp = sourceApp
        self.receivedAt = receivedAt
    }

    /// 拼成可直接填入输入框的内容：正文 + 链接。
    var composedText: String {
        var parts: [String] = []
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { parts.append(trimmed) }
        if let url = sourceURL, !url.isEmpty { parts.append(url) }
        return parts.joined(separator: "\n")
    }

    var isEmpty: Bool { composedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// URL Scheme 解析：ish://new、ish://chat?id=xxx、ish://share?text=...&url=...
enum DeepLinkService {
    static let scheme = "ish"

    enum Route: Equatable {
        case new
        case chat(id: UUID)
        case share(SharedPayload)
        case unknown
    }

    static func parse(_ url: URL) -> Route {
        guard url.scheme?.lowercased() == scheme else { return .unknown }
        switch url.host?.lowercased() ?? "" {
        case "new":
            return .new
        case "chat":
            if let idString = queryValue(named: "id", in: url),
               let id = UUID(uuidString: idString) {
                return .chat(id: id)
            }
            return .unknown
        case "share", "":
            // ish://share?text=...&url=... 或直接 ish://?text=...
            let text = queryValue(named: "text", in: url) ?? ""
            let sourceURL = queryValue(named: "url", in: url)
            let sourceApp = queryValue(named: "app", in: url)
            let payload = SharedPayload(text: text, sourceURL: sourceURL, sourceApp: sourceApp)
            return payload.isEmpty ? .unknown : .share(payload)
        default:
            return .unknown
        }
    }

    private static func queryValue(named key: String, in url: URL) -> String? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = components.queryItems else { return nil }
        return items.first { $0.name.lowercased() == key.lowercased() }?.value
    }
}

/// App Group 共享存储的键：Share Extension / 主 App / Widget 共用。
/// 本文件只依赖 Foundation，供三个 target 同时编译，故共享模型集中于此。
enum SharedStoreKeys {
    static let suiteName = "group.com.kaliking.ish.shared"
    static let pendingPayloads = "ish.shared.pending_payloads"
    static let widgetSnapshot = "ish.widget.snapshot"

    /// 读取待处理的分享内容并清空队列（避免重复导入）。
    static func drainPendingPayloads() -> [SharedPayload] {
        guard let defaults = UserDefaults(suiteName: suiteName),
              let data = defaults.data(forKey: pendingPayloads),
              let items = try? JSONDecoder().decode([SharedPayload].self, from: data) else {
            return []
        }
        defaults.removeObject(forKey: pendingPayloads)
        return items
    }

    /// 写入一条待处理分享（Share Extension 调用）。
    static func enqueue(_ payload: SharedPayload) {
        guard let defaults = UserDefaults(suiteName: suiteName) else { return }
        var items = (try? JSONDecoder().decode([SharedPayload].self,
                     from: defaults.data(forKey: pendingPayloads) ?? Data())) ?? []
        items.append(payload)
        if let data = try? JSONEncoder().encode(items) {
            defaults.set(data, forKey: pendingPayloads)
        }
    }
}

/// Widget 用的轻量会话快照：只含展示所需字段，避免 Widget 依赖完整 ChatSession 模型。
/// 由主 App 写入 App Group，Widget 读取后展示最近会话与直达链接。
struct WidgetSessionSnapshot: Codable, Identifiable, Sendable {
    let id: UUID
    var title: String
    var lastMessage: String
    var updatedAt: Date
}

struct WidgetSnapshot: Codable, Sendable {
    var sessions: [WidgetSessionSnapshot]
    var generatedAt: Date

    static let empty = WidgetSnapshot(sessions: [], generatedAt: Date())
}

enum WidgetSnapshotStore {
    /// Widget 读取。
    static func read() -> WidgetSnapshot {
        guard let defaults = UserDefaults(suiteName: SharedStoreKeys.suiteName),
              let data = defaults.data(forKey: SharedStoreKeys.widgetSnapshot),
              let snapshot = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) else {
            return .empty
        }
        return snapshot
    }
}
