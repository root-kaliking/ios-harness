//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation

/// 会话导出文档：带 schema 版本号，便于后续兼容升级。
/// 只导出会话与消息，不含密钥（密钥存 Keychain，永不导出）。
struct SessionExportDocument: Codable {
    static let format = "ish-sessions"
    static let currentVersion = 1

    let format: String
    let version: Int
    let exportedAt: Date
    let sessions: [ChatSession]

    init(sessions: [ChatSession]) {
        self.format = Self.format
        self.version = Self.currentVersion
        self.exportedAt = Date()
        self.sessions = sessions
    }

    /// 校验格式与版本：格式不符或版本过高则拒绝导入，避免数据结构不兼容。
    static func validate(_ document: SessionExportDocument) throws {
        guard document.format == format else {
            throw StoreError.corruptedData("文件格式不是 ISH 会话导出文件")
        }
        guard document.version <= currentVersion else {
            throw StoreError.corruptedData("导出文件版本 \(document.version) 高于当前支持的 \(currentVersion)")
        }
        guard document.version >= 1 else {
            throw StoreError.corruptedData("导出文件版本号无效")
        }
    }
}

/// 会话导入导出服务。
enum SessionTransferService {
    /// 导出为 JSON Data。
    static func exportData(sessions: [ChatSession]) throws -> Data {
        let document = SessionExportDocument(sessions: sessions)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(document)
    }

    /// 从 JSON Data 导入，返回会话数组。
    static func importData(_ data: Data) throws -> [ChatSession] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let document = try decoder.decode(SessionExportDocument.self, from: data)
        try SessionExportDocument.validate(document)
        return document.sessions
    }
}
