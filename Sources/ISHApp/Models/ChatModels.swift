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

/// 富工具结果中的一张卡片。actionText 点击后填入输入框，供用户一键发起后续操作。
struct RichCard: Codable, Hashable, Sendable {
    var title: String
    var subtitle: String?
    var body: String?
    var actionLabel: String?
    var actionText: String?
}

/// 富工具结果中的表格。
struct RichTable: Codable, Hashable, Sendable {
    var headers: [String]
    var rows: [[String]]
}

/// 富工具结果中的表单字段。
struct RichFormField: Codable, Hashable, Sendable, Identifiable {
    var key: String
    var label: String
    var placeholder: String?
    var defaultValue: String?
    var id: String { key }
}

/// 富工具结果中的表单。提交时用字段值替换 actionTemplate 中的 {{key}} 生成文本。
struct RichForm: Codable, Hashable, Sendable {
    var title: String
    var fields: [RichFormField]
    var submitLabel: String?
    var actionTemplate: String
}

/// 富工具结果载荷。工具脚本/远程端点返回含 ishRich 的 JSON 时解析为此结构，
/// UI 渲染为卡片/表格/表单，纯文本 content 仍回填给模型。
struct RichToolContent: Codable, Hashable, Sendable {
    var type: String  // cards | table | form
    var title: String?
    var cards: [RichCard]?
    var table: RichTable?
    var form: RichForm?
}

/// 工具执行结果。以 role=.tool 消息回填给模型，isError 让模型知道调用失败。
/// P4：richContent 可选，供 UI 渲染富结果，不影响回填给模型的纯文本 content。
struct ToolResult: Codable, Hashable, Sendable {
    var callID: String
    var name: String
    var content: String
    var isError: Bool
    var richContent: RichToolContent?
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
    /// P4：工具消息的富结果载荷；可选以兼容旧数据。
    var toolRichContent: RichToolContent?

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
        usage: TokenUsage? = nil,
        toolRichContent: RichToolContent? = nil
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
        self.toolRichContent = toolRichContent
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
