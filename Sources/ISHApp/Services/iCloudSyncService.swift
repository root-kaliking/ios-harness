//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation

/// iCloud 同步服务（可选开关，本地优先）。
/// 用 NSUbiquitousKeyValueStore 在 iPhone/iPad 间同步会话；本地 Store 始终是主数据源，
/// iCloud 仅在同一会话云端副本更新更晚时覆盖本地。
///
/// 说明：NSUbiquitousKeyValueStore 单键值有大小上限（约 1MB），图片附件体积大，
/// 上传时会剥离图片以保证同步成功——图片仍完整保存在本地，仅不跨设备同步。
/// 在 TrollStore 无签名环境或用户未登录 iCloud 时，ubiquityIdentityToken 为 nil，
/// 开关会被禁用并给出提示，应用其余功能不受影响。
enum iCloudSyncService {
    private static let store = NSUbiquitousKeyValueStore.default
    private static let sessionsKey = "ish.icloud.sessions.v1"
    /// 留足余量，超过则剥离图片后再存。
    private static let payloadByteLimit = 900_000

    /// iCloud 是否可用（已登录且容器可访问）。
    static var isAvailable: Bool {
        FileManager.default.ubiquityIdentityToken != nil
    }

    /// 上传会话到 iCloud。返回是否成功。
    @discardableResult
    static func upload(sessions: [ChatSession]) -> Bool {
        guard isAvailable else { return false }
        var payload = sessions
        var data = encode(payload)
        // 超限则去掉图片附件重试（图片只留本地）。
        if data.count > payloadByteLimit {
            payload = sessions.map { session in
                var copy = session
                copy.messages = session.messages.map { message in
                    var m = message
                    m.imageAttachments = nil
                    return m
                }
                return copy
            }
            data = encode(payload)
        }
        guard data.count <= payloadByteLimit else {
            LogService.shared.warning("iCloud 会话过大，跳过同步", subsystem: "iCloud")
            return false
        }
        store.set(data, forKey: sessionsKey)
        let synced = store.synchronize()
        LogService.shared.info("iCloud 上传 \(payload.count) 个会话，synchronize=\(synced)", subsystem: "iCloud")
        return synced
    }

    /// 从 iCloud 拉取会话，并与本地合并：按 id 去重，云端 updatedAt 更晚的覆盖本地。
    /// 返回合并后的会话数组；无云端数据或不可用时返回 nil（表示无需变更）。
    static func merge(remoteInto local: [ChatSession]) -> [ChatSession]? {
        guard isAvailable,
              let data = store.data(forKey: sessionsKey),
              let remote = try? JSONDecoder().decode([ChatSession].self, from: data) else {
            return nil
        }
        var result = local
        var added = 0
        var updated = 0
        for cloudSession in remote {
            if let index = result.firstIndex(where: { $0.id == cloudSession.id }) {
                // 云端更新更晚 → 覆盖；否则保留本地（本地优先）。
                if cloudSession.updatedAt > result[index].updatedAt {
                    // 图片只在本地存在时保留，避免云端剥离图片导致本地图片丢失。
                    var merged = cloudSession
                    merged.messages = cloudSession.messages.map { cloudMessage in
                        var m = cloudMessage
                        if m.imageAttachments == nil,
                           let localMessage = result[index].messages.first(where: { $0.id == cloudMessage.id }),
                           let images = localMessage.imageAttachments {
                            m.imageAttachments = images
                        }
                        return m
                    }
                    result[index] = merged
                    updated += 1
                }
            } else {
                result.append(cloudSession)
                added += 1
            }
        }
        if added > 0 || updated > 0 {
            LogService.shared.info("iCloud 合并：新增 \(added)，更新 \(updated)", subsystem: "iCloud")
        }
        return result
    }

    private static func encode(_ sessions: [ChatSession]) -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return (try? encoder.encode(sessions)) ?? Data()
    }
}
