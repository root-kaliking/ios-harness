//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation

/// 主 App → Widget 的桥接：把会话摘要写入 App Group，供 Widget 读取。
/// 这个文件只在主 App target 编译（依赖 ChatSession），扩展不引入。
enum WidgetBridge {
    static func writeSnapshot(sessions: [ChatSession], limit: Int = 6) {
        guard let defaults = UserDefaults(suiteName: SharedStoreKeys.suiteName) else { return }
        let items = sessions
            .filter { !$0.isArchived }
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(limit)
            .map { session in
                WidgetSessionSnapshot(
                    id: session.id,
                    title: session.title,
                    lastMessage: session.messages.last?.content ?? "暂无消息",
                    updatedAt: session.updatedAt
                )
            }
        let snapshot = WidgetSnapshot(sessions: Array(items), generatedAt: Date())
        if let data = try? JSONEncoder().encode(snapshot) {
            defaults.set(data, forKey: SharedStoreKeys.widgetSnapshot)
        }
    }
}
