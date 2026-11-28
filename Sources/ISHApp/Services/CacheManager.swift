//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation

/// 缓存管理：统计并清理网络响应缓存与临时导出文件。
/// 只处理可重建的缓存数据，绝不触碰会话库、模型配置与 Keychain。
enum CacheManager {
    /// 当前缓存占用（字节）。
    static func totalBytes() -> Int64 {
        var total = Int64(URLCache.shared.currentDiskUsage)
        total += Int64(URLCache.shared.currentMemoryUsage)
        for url in temporaryExportFiles() {
            total += fileSize(of: url)
        }
        return total
    }

    /// 清除缓存：网络缓存 + 临时导出文件 + 临时目录下的截图。
    static func clear() {
        URLCache.shared.removeAllCachedResponses()
        for url in temporaryExportFiles() {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// 人类可读的大小，如 "1.2 MB"。
    static func formatted(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        return formatter.string(fromByteCount: bytes)
    }

    /// 本应用写入临时目录的导出文件。
    private static func temporaryExportFiles() -> [URL] {
        let tmp = FileManager.default.temporaryDirectory
        let items = (try? FileManager.default.contentsOfDirectory(
            at: tmp,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        return items.filter { $0.lastPathComponent.hasPrefix("ISH-") }
    }

    private static func fileSize(of url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(values?.fileSize ?? 0)
    }
}
