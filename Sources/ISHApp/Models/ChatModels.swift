//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation

/// 消息角色。
enum MessageRole: String, Codable, Sendable {
    case system
    case user
    case assistant
    case tool
}

/// 单条消息。骨架阶段用 struct，持久化阶段改为 @Model。
/// branchID 用于「重新生成」时把旧回复保留在另一分支，实现分支式历史。
struct ChatMessage: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var role: MessageRole
    var content: String
    var createdAt: Date
    var branchID: UUID

    init(
        id: UUID = UUID(),
        role: MessageRole,
        content: String,
        createdAt: Date = Date(),
        branchID: UUID = UUID()
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.createdAt = createdAt
        self.branchID = branchID
    }
}

/// 一个会话。骨架阶段仅定义结构，持久化阶段接 SwiftData。
struct ChatSession: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var title: String
    var createdAt: Date
    var updatedAt: Date
    var isArchived: Bool
    var modelPresetID: UUID?
    var messages: [ChatMessage]

    init(
        id: UUID = UUID(),
        title: String = "新会话",
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        isArchived: Bool = false,
        modelPresetID: UUID? = nil,
        messages: [ChatMessage] = []
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.isArchived = isArchived
        self.modelPresetID = modelPresetID
        self.messages = messages
    }

    /// 首次启动的示例会话（仅用于空库种子，内容对用户无害）。
    static let sampleData: [ChatSession] = [
        ChatSession(
            title: "欢迎使用 ISH",
            messages: [
                ChatMessage(role: .assistant, content: "你好！我是 ISH，一个独立开发的原生 iOS AI Agent 客户端。请先在「模型」页配置 API 地址与密钥，然后开始对话。")
            ]
        )
    ]
}
