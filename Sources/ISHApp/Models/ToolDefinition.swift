//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation

/// 工具执行来源。首期只启用 local，remote 为远程主机调度（HTTP API）。
enum ToolSource: String, Codable, CaseIterable, Identifiable, Sendable {
    case local
    case remote

    var id: String { rawValue }

    var title: String {
        switch self {
        case .local: return "本地工具"
        case .remote: return "远程调度"
        }
    }
}

/// 工具定义（对应 function calling 的 function 描述）。
struct ToolDefinition: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var name: String
    var toolDescription: String
    var source: ToolSource
    /// JSON Schema 字符串，描述入参。
    var parametersSchema: String
    var isEnabled: Bool

    init(
        id: UUID = UUID(),
        name: String = "",
        toolDescription: String = "",
        source: ToolSource = .local,
        parametersSchema: String = "{}",
        isEnabled: Bool = true
    ) {
        self.id = id
        self.name = name
        self.toolDescription = toolDescription
        self.source = source
        self.parametersSchema = parametersSchema
        self.isEnabled = isEnabled
    }
}
