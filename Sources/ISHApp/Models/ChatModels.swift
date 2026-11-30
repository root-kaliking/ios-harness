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

/// 模型发起的一次工具调用请求。arguments 为 JSON 对象字符串。
/// id 由服务端给出（OpenAI 的 call_xxx / Anthropic 的 toolu_xxx），回填结果时一一对应。
struct ToolCall: Codable, Hashable, Sendable, Identifiable {
    let id: String
    var name: String
    var arguments: String

    init(id: String = UUID().uuidString, name: String, arguments: String = "{}") {
        self.id = id
        self.name = name
        self.arguments = arguments
    }
}

/// 工具执行结果。以 role=.tool 消息回填给模型，isError 让模型知道调用失败。
struct ToolResult: Codable, Hashable, Sendable {
    var callID: String
    var name: String
    var content: String
    var isError: Bool
}

/// 随用户消息发送的图片附件。以原始字节持久化，请求时按协议编码为 base64。
struct ImageAttachment: Codable, Hashable, Sendable, Identifiable {
    var id: UUID
    /// 如 image/jpeg、image/png，供两种协议声明 media_type。
    var mimeType: String
    var data: Data

    init(id: UUID = UUID(), mimeType: String, data: Data) {
        self.id = id
        self.mimeType = mimeType
        self.data = data
    }

    /// base64 字符串，构造多模态请求体时使用。
    var base64: String { data.base64EncodedString() }
}

/// 单条消息。branchID 用于「重新生成」时把不同回复区分为不同分支。
/// replyToID 记录 assistant 回复的是哪条用户消息，用于聚合分支、切换展示。
/// toolCalls 仅 assistant 使用；toolCallID/toolName 仅 tool 消息使用。
/// 新增字段均为 Optional，旧数据（旧导出文件 / 旧 store）解码时自动为 nil，向后兼容。
struct ChatMessage: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var role: MessageRole
    var content: String
    var createdAt: Date
    var branchID: UUID
    var replyToID: UUID?
    var toolCalls: [ToolCall]?
    var toolCallID: String?
    var toolName: String?
    var imageAttachments: [ImageAttachment]?
    /// 该 assistant 回复消耗的 token；可选以兼容旧数据。
    var usage: TokenUsage?

    init(
        id: UUID = UUID(),
        role: MessageRole,
        content: String,
        createdAt: Date = Date(),
        branchID: UUID = UUID(),
        replyToID: UUID? = nil,
        toolCalls: [ToolCall]? = nil,
        toolCallID: String? = nil,
        toolName: String? = nil,
        imageAttachments: [ImageAttachment]? = nil,
        usage: TokenUsage? = nil
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.createdAt = createdAt
        self.branchID = branchID
        self.replyToID = replyToID
        self.toolCalls = toolCalls
        self.toolCallID = toolCallID
        self.toolName = toolName
        self.imageAttachments = imageAttachments
        self.usage = usage
    }
}

/// 一个会话。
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
