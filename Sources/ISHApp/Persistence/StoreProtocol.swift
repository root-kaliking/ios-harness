//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation

/// 统一持久化接口。上层只依赖此协议，不关心底层是 SwiftData 还是 JSON 文件。
/// 所有实体以 Codable struct（Models/）形式进出，Store 负责转换与存储。
protocol SessionStoring {
    // 会话
    func fetchSessions() throws -> [ChatSession]
    func upsertSessions(_ sessions: [ChatSession]) throws
    func deleteSession(id: UUID) throws

    // 模型预设
    func fetchPresets() throws -> [ModelPreset]
    func upsertPresets(_ presets: [ModelPreset]) throws

    // 工具定义
    func fetchTools() throws -> [ToolDefinition]
    func upsertTools(_ tools: [ToolDefinition]) throws

    // 系统提示词
    func fetchSystemPrompt() throws -> String?
    func saveSystemPrompt(_ prompt: String) throws

    // 提示词模板库
    func fetchPromptTemplates() throws -> [PromptTemplate]
    func upsertPromptTemplates(_ templates: [PromptTemplate]) throws
}

/// 持久化错误。
enum StoreError: LocalizedError {
    case notAvailable
    case corruptedData(String)
    case ioFailure(Error)

    var errorDescription: String? {
        switch self {
        case .notAvailable: return "当前系统版本不支持持久化存储。"
        case .corruptedData(let detail): return "本地数据损坏：\(detail)"
        case .ioFailure(let error): return "数据读写失败：\(error.localizedDescription)"
        }
    }
}

/// Store 工厂：按系统版本选择实现。
/// iOS 17+ 用 SwiftData；iOS 16 用 Codable JSON 文件。
enum StoreFactory {
    static func makeStore() -> SessionStoring {
        if #available(iOS 17.0, *) {
            return SwiftDataStore()
        } else {
            return JSONFileStore()
        }
    }
}
