//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation

/// 模型计价规则。modelPattern 对 modelName 做大小写不敏感的「包含」匹配。
/// 单价单位为「美元 / 100 万 token」。仅用于本地估算，实际账单以服务商为准。
struct PriceRule: Codable, Hashable, Identifiable, Sendable {
    let id: UUID
    var modelPattern: String
    var inputPerMillion: Double
    var outputPerMillion: Double

    init(
        id: UUID = UUID(),
        modelPattern: String,
        inputPerMillion: Double,
        outputPerMillion: Double
    ) {
        self.id = id
        self.modelPattern = modelPattern
        self.inputPerMillion = inputPerMillion
        self.outputPerMillion = outputPerMillion
    }
}

/// 用量账本：全局累计 token 与请求次数，存 UserDefaults（轻量单值，不入 Store）。
struct UsageLedger: Codable, Hashable, Sendable {
    var promptTokens: Int = 0
    var completionTokens: Int = 0
    var requestCount: Int = 0

    static let zero = UsageLedger()

    var totalTokens: Int { promptTokens + completionTokens }

    mutating func record(_ usage: TokenUsage) {
        promptTokens += usage.promptTokens
        completionTokens += usage.completionTokens
        requestCount += 1
    }
}

/// 费用估算：按模型名匹配价格规则，计算某次用量对应的美元金额。
/// 用户自定义规则优先；多条命中时取 pattern 最长者（更具体）。
enum CostEstimator {
    /// 内置参考价（USD / 1M token）。价格会变动，仅作估算基准，可在设置里覆盖。
    static let builtInRules: [PriceRule] = [
        PriceRule(modelPattern: "gpt-4o-mini", inputPerMillion: 0.15, outputPerMillion: 0.60),
        PriceRule(modelPattern: "gpt-4o", inputPerMillion: 2.50, outputPerMillion: 10.0),
        PriceRule(modelPattern: "gpt-4.1-mini", inputPerMillion: 0.40, outputPerMillion: 1.60),
        PriceRule(modelPattern: "gpt-4.1", inputPerMillion: 2.00, outputPerMillion: 8.00),
        PriceRule(modelPattern: "deepseek-reasoner", inputPerMillion: 0.55, outputPerMillion: 2.19),
        PriceRule(modelPattern: "deepseek-chat", inputPerMillion: 0.27, outputPerMillion: 1.10),
        PriceRule(modelPattern: "claude-3-5-sonnet", inputPerMillion: 3.00, outputPerMillion: 15.0),
        PriceRule(modelPattern: "claude-sonnet-4", inputPerMillion: 3.00, outputPerMillion: 15.0),
        PriceRule(modelPattern: "claude-3-7-sonnet", inputPerMillion: 3.00, outputPerMillion: 15.0)
    ]

    /// 命中规则：按「用户自定义 > 每日价格目录 > 内置参考价」分组优先，
    /// 同组内取 pattern 最长（最具体）的一条。
    static func matchedRule(
        for modelName: String,
        customRules: [PriceRule],
        catalogRules: [PriceRule] = []
    ) -> PriceRule? {
        let lower = modelName.lowercased()
        func best(in rules: [PriceRule]) -> PriceRule? {
            rules.filter {
                !$0.modelPattern.isEmpty && lower.contains($0.modelPattern.lowercased())
            }
            .max { $0.modelPattern.count < $1.modelPattern.count }
        }
        return best(in: customRules) ?? best(in: catalogRules) ?? best(in: builtInRules)
    }

    /// 返回估算美元金额；无匹配规则时返回 nil（UI 显示"未配置单价"）。
    static func costUSD(
        usage: TokenUsage,
        modelName: String,
        customRules: [PriceRule],
        catalogRules: [PriceRule] = []
    ) -> Double? {
        guard let rule = matchedRule(
            for: modelName,
            customRules: customRules,
            catalogRules: catalogRules
        ) else { return nil }
        let input = Double(usage.promptTokens) / 1_000_000 * rule.inputPerMillion
        let output = Double(usage.completionTokens) / 1_000_000 * rule.outputPerMillion
        return input + output
    }

    /// 金额格式化：$0.0123（小额保留 4 位）。
    static func formatUSD(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = value > 0 && value < 0.01 ? 4 : 2
        formatter.maximumFractionDigits = value > 0 && value < 0.01 ? 4 : 2
        let number = formatter.string(from: NSNumber(value: value)) ?? String(format: "%.4f", value)
        return "$\(number)"
    }
}
