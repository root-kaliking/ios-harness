//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation
import SwiftData

// 本文件仅在 iOS 17+ 参与编译。SwiftData 实体与迁移计划在此集中定义。
// 数据模型与 Models/ 下的 Codable struct 一一对应，Store 层负责双向转换。

// MARK: - 会话实体

/// 会话实体。与 ChatSession 对应，消息用级联删除关系持有。
@available(iOS 17.0, *)
@Model
final class SessionEntity {
    @Attribute(.unique) var id: UUID
    var title: String
    var createdAt: Date
    var updatedAt: Date
    var isArchived: Bool
    var modelPresetID: UUID?

    @Relationship(deleteRule: .cascade, inverse: \MessageEntity.session)
    var messages: [MessageEntity] = []

    init(
        id: UUID = UUID(),
        title: String = "新会话",
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        isArchived: Bool = false,
        modelPresetID: UUID? = nil
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.isArchived = isArchived
        self.modelPresetID = modelPresetID
    }
}

// MARK: - 消息实体

/// 消息实体。与 ChatMessage 对应，branchID 支持分支式重新生成。
@available(iOS 17.0, *)
@Model
final class MessageEntity {
    @Attribute(.unique) var id: UUID
    var roleRaw: String
    var content: String
    var createdAt: Date
    var branchID: UUID
    var session: SessionEntity?

    init(
        id: UUID = UUID(),
        roleRaw: String,
        content: String,
        createdAt: Date = Date(),
        branchID: UUID = UUID(),
        session: SessionEntity? = nil
    ) {
        self.id = id
        self.roleRaw = roleRaw
        self.content = content
        self.createdAt = createdAt
        self.branchID = branchID
        self.session = session
    }

    var role: MessageRole {
        get { MessageRole(rawValue: roleRaw) ?? .assistant }
        set { roleRaw = newValue.rawValue }
    }
}

// MARK: - 模型预设实体

/// 模型预设实体。keychainKey 只存引用名，不存密钥明文。
@available(iOS 17.0, *)
@Model
final class ModelPresetEntity {
    @Attribute(.unique) var id: UUID
    var name: String
    var apiProtocolRaw: String
    var baseURL: String
    var modelName: String
    var keychainKey: String?
    /// 自定义请求头序列化为 JSON Data（SwiftData 不直接支持 Dictionary 存储）。
    var customHeadersData: Data
    var connectTimeout: Double
    var readTimeout: Double

    init(
        id: UUID = UUID(),
        name: String = "新预设",
        apiProtocolRaw: String = APIProtocol.openAICompatible.rawValue,
        baseURL: String = "",
        modelName: String = "",
        keychainKey: String? = nil,
        customHeadersData: Data = Data(),
        connectTimeout: Double = 10,
        readTimeout: Double = 120
    ) {
        self.id = id
        self.name = name
        self.apiProtocolRaw = apiProtocolRaw
        self.baseURL = baseURL
        self.modelName = modelName
        self.keychainKey = keychainKey
        self.customHeadersData = customHeadersData
        self.connectTimeout = connectTimeout
        self.readTimeout = readTimeout
    }

    var apiProtocol: APIProtocol {
        get { APIProtocol(rawValue: apiProtocolRaw) ?? .openAICompatible }
        set { apiProtocolRaw = newValue.rawValue }
    }

    var customHeaders: [String: String] {
        get {
            (try? JSONDecoder().decode([String: String].self, from: customHeadersData)) ?? [:]
        }
        set {
            customHeadersData = (try? JSONEncoder().encode(newValue)) ?? Data()
        }
    }
}

// MARK: - 工具定义实体

/// 工具定义实体。与 ToolDefinition 对应。
@available(iOS 17.0, *)
@Model
final class ToolDefinitionEntity {
    @Attribute(.unique) var id: UUID
    var name: String
    var toolDescription: String
    var sourceRaw: String
    var parametersSchema: String
    var isEnabled: Bool

    init(
        id: UUID = UUID(),
        name: String = "",
        toolDescription: String = "",
        sourceRaw: String = ToolSource.local.rawValue,
        parametersSchema: String = "{}",
        isEnabled: Bool = true
    ) {
        self.id = id
        self.name = name
        self.toolDescription = toolDescription
        self.sourceRaw = sourceRaw
        self.parametersSchema = parametersSchema
        self.isEnabled = isEnabled
    }

    var source: ToolSource {
        get { ToolSource(rawValue: sourceRaw) ?? .local }
        set { sourceRaw = newValue.rawValue }
    }
}

// MARK: - Schema 版本与迁移计划

/// 当前 schema 版本 V1。后续结构变更新增 V2 并在 migrationPlan 中登记阶段。
@available(iOS 17.0, *)
enum ISHSchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [SessionEntity.self, MessageEntity.self, ModelPresetEntity.self, ToolDefinitionEntity.self]
    }
}

/// 迁移计划骨架。V1 为初始版本无需迁移阶段；后续按轻量迁移追加。
@available(iOS 17.0, *)
enum ISHMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [ISHSchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}
