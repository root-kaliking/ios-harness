//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation

/// 在线插件索引条目：市场元数据 + 完整清单。
/// 索引内嵌 manifest，一次拉取即可展示详情并一键安装，无需二次下载。
struct PluginIndexEntry: Identifiable, Codable, Hashable, Sendable {
    let id: String            // 等于 manifest.id，便于判重
    var manifest: PluginManifest
    var category: String?
    var tags: [String]
    var featured: Bool

    enum CodingKeys: String, CodingKey {
        case id, manifest, category, tags, featured
    }

    init(
        id: String,
        manifest: PluginManifest,
        category: String? = nil,
        tags: [String] = [],
        featured: Bool = false
    ) {
        self.id = id
        self.manifest = manifest
        self.category = category
        self.tags = tags
        self.featured = featured
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let manifest = try c.decode(PluginManifest.self, forKey: .manifest)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? manifest.id
        self.manifest = manifest
        category = try c.decodeIfPresent(String.self, forKey: .category)
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        featured = try c.decodeIfPresent(Bool.self, forKey: .featured) ?? false
    }
}

/// 在线插件索引（对应仓库 data/plugin_index.json，schemaVersion=1）。
struct PluginIndex: Codable, Sendable {
    let schemaVersion: Int
    let generatedAt: String
    let source: String
    let pluginCount: Int
    let plugins: [PluginIndexEntry]
}

/// 插件索引的下载、缓存与节流。纯网络/编解码逻辑，不持有 UI 状态。
enum PluginIndexService {
    /// 仓库中随 App 版本更新的插件索引 raw 地址。
    static let indexURL = URL(string: "https://raw.githubusercontent.com/root-kaliking/ios-harness/main/data/plugin_index.json")!

    /// 默认自动刷新间隔：24 小时。
    static let defaultRefreshInterval: TimeInterval = 24 * 60 * 60

    private static let cachedDataKey = "ish.plugin.index.data"
    private static let lastSyncKey = "ish.plugin.index.lastSync"

    enum IndexError: LocalizedError {
        case unsupportedSchema(Int)
        case badStatus(Int)

        var errorDescription: String? {
            switch self {
            case .unsupportedSchema(let v): return "插件索引版本不受支持（v\(v)）"
            case .badStatus(let code): return "下载插件索引失败（HTTP \(code)）"
            }
        }
    }

    /// 从 raw 地址拉取最新索引（绕过本地缓存）。
    static func fetch() async throws -> PluginIndex {
        var request = URLRequest(url: indexURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("ish-plugin-client/1.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw IndexError.badStatus(http.statusCode)
        }
        let index = try JSONDecoder().decode(PluginIndex.self, from: data)
        guard index.schemaVersion == 1 else { throw IndexError.unsupportedSchema(index.schemaVersion) }
        return index
    }

    /// 读取上次成功同步缓存的索引。
    static func loadCached() -> PluginIndex? {
        guard let data = UserDefaults.standard.data(forKey: cachedDataKey) else { return nil }
        return try? JSONDecoder().decode(PluginIndex.self, from: data)
    }

    /// 缓存索引并记录同步时间。
    static func saveCached(_ index: PluginIndex) {
        guard let data = try? JSONEncoder().encode(index) else { return }
        UserDefaults.standard.set(data, forKey: cachedDataKey)
        UserDefaults.standard.set(Date(), forKey: lastSyncKey)
    }

    static var lastSyncDate: Date? {
        UserDefaults.standard.object(forKey: lastSyncKey) as? Date
    }

    /// 是否应触发刷新：强制刷新忽略节流；否则距上次同步超过间隔才刷新。
    static func shouldRefresh(force: Bool, interval: TimeInterval, now: Date = Date()) -> Bool {
        if force { return true }
        guard let last = lastSyncDate else { return true }
        return now.timeIntervalSince(last) >= interval
    }

    /// 解析索引生成时间为可读文案；失败时返回原始字符串。
    static func formattedGeneratedAt(_ index: PluginIndex) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        guard let date = formatter.date(from: index.generatedAt) else { return index.generatedAt }
        let display = DateFormatter()
        display.dateStyle = .medium
        display.timeStyle = .short
        return display.string(from: date)
    }
}
