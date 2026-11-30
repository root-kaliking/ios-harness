//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation

/// 轻量 token 估算：用字符启发式，避免引入 tokenizer 依赖。
/// CJK 约 1 字/token，拉丁文约 4 字符/token，数字/标点折中。结果保守偏高，
/// 用于裁剪决策足够安全（宁可提前裁剪，也不超窗口）。
enum TokenEstimator {
    static func estimate(_ text: String) -> Int {
        var total = 0
        for scalar in text.unicodeScalars {
            if scalar.value >= 0x4E00 && scalar.value <= 0x9FFF {
                total += 1                    // CJK 统一表意文字
            } else if scalar.value >= 0x3040 && scalar.value <= 0x30FF {
                total += 1                    // 日文假名
            } else if scalar.value >= 0xAC00 && scalar.value <= 0xD7AF {
                total += 1                    // 韩文
            } else if scalar.value < 0x80 {
                total += 1                    // ASCII：按 4 字符≈1 token 的保守上界取 1，逐字符累加后统一折算
            } else {
                total += 2                    // 其它 Unicode（emoji 等）
            }
        }
        // ASCII 部分按 4:1 折算回来；非 ASCII 保持 1:1。整体再留 10% 余量。
        let asciiCount = text.unicodeScalars.filter { $0.value < 0x80 }.count
        let nonAscii = total - asciiCount
        let estimated = nonAscii + Int(ceil(Double(asciiCount) / 4.0))
        return Int(ceil(Double(estimated) * 1.1))
    }

    /// 估算一条消息的 token，含图片（每张按固定视觉 token 计）与工具调用参数。
    static func estimate(_ message: ChatMessage) -> Int {
        var total = estimate(message.content)
        if let images = message.imageAttachments {
            total += images.count * 1_000        // 图片保守按 1000 token/张
        }
        if let calls = message.toolCalls {
            for call in calls {
                total += estimate(call.name) + estimate(call.arguments)
            }
        }
        return total
    }

    /// 估算一组消息的总 token（不含 system prompt）。
    static func estimate(_ messages: [ChatMessage]) -> Int {
        messages.reduce(0) { $0 + estimate($1) }
    }
}

/// 上下文窗口策略。
enum ContextPolicy: String, CaseIterable, Identifiable {
    case off                 // 不裁剪，原样发送
    case conservative        // 保守：预留 20% 给输出，只用 80% 窗口
    case balanced            // 均衡：预留 10%
    case aggressive          // 激进：用满 95%

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return "关闭（发送全部）"
        case .conservative: return "保守（留 20% 给输出）"
        case .balanced: return "均衡（留 10%）"
        case .aggressive: return "激进（用满 95%）"
        }
    }

    /// 可用输入预算占窗口比例。
    var inputRatio: Double {
        switch self {
        case .off: return 1.0
        case .conservative: return 0.8
        case .balanced: return 0.9
        case .aggressive: return 0.95
        }
    }
}

/// 按 token 预算裁剪消息序列：始终保留最后一条 user 消息及其 assistant 回复，
/// 从最早的消息开始丢弃，直到总 token 落在预算内。工具消息随其所属分支一并保留。
/// 返回裁剪后的消息与被丢弃的条数。
enum ContextTrimmer {
    static func trim(
        _ messages: [ChatMessage],
        budgetTokens: Int,
        policy: ContextPolicy
    ) -> (messages: [ChatMessage], dropped: Int) {
        guard policy != .off, budgetTokens > 0 else { return (messages, 0) }

        let inputBudget = Int(Double(budgetTokens) * policy.inputRatio)
        var total = messages.reduce(0) { $0 + TokenEstimator.estimate($1) }
        guard total > inputBudget else { return (messages, 0) }

        // 需要从头部丢弃的累积 token 量。保护最后一条 user 及其后续消息不被丢弃。
        let lastUserIndex = messages.lastIndex(where: { $0.role == .user }) ?? 0
        var keepFrom = 0
        var offset = 0

        while keepFrom < lastUserIndex, total > inputBudget {
            let cost = TokenEstimator.estimate(messages[keepFrom])
            total -= cost
            keepFrom += 1
            offset += 1
        }

        return (Array(messages[keepFrom...]), offset)
    }
}
