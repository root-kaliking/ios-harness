//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation

/// 一次模型请求消耗的 token 计数。prompt=输入，completion=输出。
/// 作为 Optional 字段挂在 assistant 消息上，旧数据解码为 nil，向后兼容。
struct TokenUsage: Codable, Hashable, Sendable {
    var promptTokens: Int
    var completionTokens: Int

    var totalTokens: Int { promptTokens + completionTokens }

    static let zero = TokenUsage(promptTokens: 0, completionTokens: 0)

    static func + (lhs: TokenUsage, rhs: TokenUsage) -> TokenUsage {
        TokenUsage(
            promptTokens: lhs.promptTokens + rhs.promptTokens,
            completionTokens: lhs.completionTokens + rhs.completionTokens
        )
    }
}

/// 跨 SSE 事件收集 usage：OpenAI 仅在末帧给出全量；Anthropic 的 output_tokens
/// 是「到目前为止的累计值」，会在多个 message_delta 中递增重复出现。
/// 因此按字段取最大值合并，两种协议都得到最终用量。
struct UsageCollector {
    private(set) var promptTokens = 0
    private(set) var completionTokens = 0

    mutating func collect(_ delta: TokenUsage?) {
        guard let delta else { return }
        promptTokens = max(promptTokens, delta.promptTokens)
        completionTokens = max(completionTokens, delta.completionTokens)
    }

    var total: TokenUsage {
        TokenUsage(promptTokens: promptTokens, completionTokens: completionTokens)
    }

    var isEmpty: Bool { promptTokens == 0 && completionTokens == 0 }
}
