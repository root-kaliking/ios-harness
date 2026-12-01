//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation

/// 服务端生成的模型价格目录（对应仓库 data/model_prices.json，schemaVersion=1）。
/// 单价单位：美元 / 百万 token。
struct PriceCatalog: Decodable, Sendable {
    let schemaVersion: Int
    let generatedAt: String
    let source: String
    let sourceURL: String
    let currency: String
    let unit: String
    let modelCount: Int
    let rules: [PriceCatalogRule]
}

/// 目录中的单条计价规则。比 PriceRule 多带来源与上下文窗口的可选元数据。
struct PriceCatalogRule: Decodable, Sendable {
    let modelPattern: String
    let inputPerMillion: Double
    let outputPerMillion: Double
    let provider: String?
    let contextWindow: Int?
}

extension PriceRule {
    /// 从目录条目构造规则；id 由 pattern 稳定派生，避免刷新后列表 key 抖动。
    init(from catalogRule: PriceCatalogRule) {
        self.init(
            id: Self.stableID(for: catalogRule.modelPattern),
            modelPattern: catalogRule.modelPattern,
            inputPerMillion: catalogRule.inputPerMillion,
            outputPerMillion: catalogRule.outputPerMillion
        )
    }

    /// 基于 pattern 的确定性 UUID（FNV-1a 派生），同一模型名始终得到同一 id。
    static func stableID(for pattern: String) -> UUID {
        var hash: UInt64 = 1_469_598_103_934_665_603_7
        for byte in pattern.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1_099_511_628_211
        }
        let high = hash
        let low = hash &* 0x9E37_79B9_7F4A_7C15
        let bytes: [UInt8] = [
            UInt8(truncatingIfNeeded: high >> 56), UInt8(truncatingIfNeeded: high >> 48),
            UInt8(truncatingIfNeeded: high >> 40), UInt8(truncatingIfNeeded: high >> 32),
            UInt8(truncatingIfNeeded: high >> 24), UInt8(truncatingIfNeeded: high >> 16),
            UInt8(truncatingIfNeeded: high >> 8), UInt8(truncatingIfNeeded: high),
            UInt8(truncatingIfNeeded: low >> 56), UInt8(truncatingIfNeeded: low >> 48),
            UInt8(truncatingIfNeeded: low >> 40), UInt8(truncatingIfNeeded: low >> 32),
            UInt8(truncatingIfNeeded: low >> 24), UInt8(truncatingIfNeeded: low >> 16),
            UInt8(truncatingIfNeeded: low >> 8), UInt8(truncatingIfNeeded: low)
        ]
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }
}

/// 价格目录的下载、缓存与节流。纯网络/编解码逻辑，不持有 UI 状态。
enum PriceCatalogService {
    /// 仓库中每日更新的价格目录 raw 地址。
    static let catalogURL = URL(string: "https://raw.githubusercontent.com/root-kaliking/ios-harness/main/data/model_prices.json")!

    /// 默认自动刷新间隔：24 小时。
    static let defaultRefreshInterval: TimeInterval = 24 * 60 * 60

    private static let cachedDataKey = "ish.price.catalog.data"
    private static let lastSyncKey = "ish.price.catalog.lastSync"

    enum CatalogError: LocalizedError {
        case unsupportedSchema(Int)
        case emptyRules
        case badStatus(Int)

        var errorDescription: String? {
            switch self {
            case .unsupportedSchema(let v): return "价格目录版本不受支持（v\(v)）"
            case .emptyRules: return "价格目录为空"
            case .badStatus(let code): return "下载失败（HTTP \(code)）"
            }
        }
    }

    /// 从 raw 地址拉取最新目录（绕过本地缓存，确保拿到当日价格）。
    static func fetch() async throws -> PriceCatalog {
        var request = URLRequest(url: catalogURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("ish-price-client/1.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw CatalogError.badStatus(http.statusCode)
        }
        let catalog = try JSONDecoder().decode(PriceCatalog.self, from: data)
        guard catalog.schemaVersion == 1 else { throw CatalogError.unsupportedSchema(catalog.schemaVersion) }
        guard !catalog.rules.isEmpty else { throw CatalogError.emptyRules }
        return catalog
    }

    /// 读取上次成功同步缓存的目录。
    static func loadCached() -> PriceCatalog? {
        guard let data = UserDefaults.standard.data(forKey: cachedDataKey) else { return nil }
        return try? JSONDecoder().decode(PriceCatalog.self, from: data)
    }

    /// 缓存目录并记录同步时间。
    static func saveCached(_ catalog: PriceCatalog) {
        guard let data = try? JSONEncoder().encode(catalog) else { return }
        UserDefaults.standard.set(data, forKey: cachedDataKey)
        UserDefaults.standard.set(Date(), forKey: lastSyncKey)
    }

    /// 上次成功同步时间。
    static var lastSyncDate: Date? {
        UserDefaults.standard.object(forKey: lastSyncKey) as? Date
    }

    /// 是否应触发刷新：强制刷新忽略节流；否则距上次同步超过间隔才刷新。
    static func shouldRefresh(force: Bool, interval: TimeInterval, now: Date = Date()) -> Bool {
        if force { return true }
        guard let last = lastSyncDate else { return true }
        return now.timeIntervalSince(last) >= interval
    }

    /// 把目录条目转换为可参与匹配的计价规则。
    static func rules(from catalog: PriceCatalog) -> [PriceRule] {
        catalog.rules
            .filter { !$0.modelPattern.isEmpty }
            .map(PriceRule.init(from:))
    }

    /// 解析目录生成时间为可读文案；失败时返回原始字符串。
    static func formattedGeneratedAt(_ catalog: PriceCatalog) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        guard let date = formatter.date(from: catalog.generatedAt) else { return catalog.generatedAt }
        let display = DateFormatter()
        display.dateStyle = .medium
        display.timeStyle = .short
        return display.string(from: date)
    }
}
