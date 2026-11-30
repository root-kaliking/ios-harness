//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation
import SwiftData

// 本文件仅在 iOS 17+ 参与编译。SwiftData 实体与迁移计划在此集中定义。
// 数据模型与 Models/ 下的 Codable struct 一一对应，Store 层负责双向转换。

// MARK: - 会话实体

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

/// 消息实体。toolCalls 序列化为 JSON Data；新增字段均带默认值，
/// SwiftData 自动轻量迁移可为存量库补列（无需自定义 MigrationStage）。
@available(iOS 17.0, *)
@Model
final class MessageEntity {
    @Attribute(.unique) var id: UUID
    var roleRaw: String
    var content: String
    var createdAt: Date
    var branchID: UUID
    var toolCallsData: Data = Data()
    var toolCallID: String?
    var toolName: String?
    /// assistant 回复的用户消息 id，用于分支聚合与切换。
    var replyToID: UUID?
    /// 图片附件（JSON 编码的 [ImageAttachment]），随用户消息持久化。
    var imagesData: Data = Data()
    /// token 用量（JSON 编码的 TokenUsage），随 assistant 消息持久化。
    var usageData: Data = Data()
    var session: SessionEntity?

    init(
        id: UUID = UUID(),
        roleRaw: String,
        content: String,
        createdAt: Date = Date(),
        branchID: UUID = UUID(),
        toolCallsData: Data = Data(),
        toolCallID: String? = nil,
        toolName: String? = nil,
        replyToID: UUID? = nil,
        imagesData: Data = Data(),
        usageData: Data = Data(),
        session: SessionEntity? = nil
    ) {
        self.id = id
        self.roleRaw = roleRaw
        self.content = content
        self.createdAt = createdAt
        self.branchID = branchID
        self.toolCallsData = toolCallsData
        self.toolCallID = toolCallID
        self.toolName = toolName
        self.replyToID = replyToID
        self.imagesData = imagesData
        self.usageData = usageData
        self.session = session
    }

    var role: MessageRole {
        get { MessageRole(rawValue: roleRaw) ?? .assistant }
        set { roleRaw = newValue.rawValue }
    }

    var toolCalls: [ToolCall]? {
        get {
            guard !toolCallsData.isEmpty,
                  let calls = try? JSONDecoder().decode([ToolCall].self, from: toolCallsData) else { return nil }
            return calls
        }
        set { toolCallsData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    var imageAttachments: [ImageAttachment]? {
        get {
            guard !imagesData.isEmpty,
                  let items = try? JSONDecoder().decode([ImageAttachment].self, from: imagesData) else { return nil }
            return items
        }
        set { imagesData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    var usage: TokenUsage? {
        get {
            guard !usageData.isEmpty,
                  let value = try? JSONDecoder().decode(TokenUsage.self, from: usageData) else { return nil }
            return value
        }
        set { usageData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }
}

// MARK: - 模型预设实体

@available(iOS 17.0, *)
@Model
final class ModelPresetEntity {
    @Attribute(.unique) var id: UUID
    var name: String
    var apiProtocolRaw: String
    var baseURL: String
    var modelName: String
    var keychainKey: String?
    var customHeadersData: Data
    var connectTimeout: Double
    var readTimeout: Double
    var contextWindowTokens: Int = 128_000

    init(
        id: UUID = UUID(),
        name: String = "新预设",
        apiProtocolRaw: String = APIProtocol.openAICompatible.rawValue,
        baseURL: String = "",
        modelName: String = "",
        keychainKey: String? = nil,
        customHeadersData: Data = Data(),
        connectTimeout: Double = 10,
        readTimeout: Double = 120,
        contextWindowTokens: Int = 128_000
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
        self.contextWindowTokens = contextWindowTokens
    }

    var apiProtocol: APIProtocol {
        get { APIProtocol(rawValue: apiProtocolRaw) ?? .openAICompatible }
        set { apiProtocolRaw = newValue.rawValue }
    }

    var customHeaders: [String: String] {
        get { (try? JSONDecoder().decode([String: String].self, from: customHeadersData)) ?? [:] }
        set { customHeadersData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }
}

// MARK: - 工具定义实体

@available(iOS 17.0, *)
@Model
final class ToolDefinitionEntity {
    @Attribute(.unique) var id: UUID
    var name: String
    var toolDescription: String
    var sourceRaw: String
    var parametersSchema: String
    var isEnabled: Bool
    var remoteEndpoint: String
    var remoteMethodRaw: String
    var remoteHeadersData: Data
    var remoteTimeout: Double

    init(
        id: UUID = UUID(),
        name: String = "",
        toolDescription: String = "",
        sourceRaw: String = ToolSource.local.rawValue,
        parametersSchema: String = "{}",
        isEnabled: Bool = true,
        remoteEndpoint: String = "",
        remoteMethodRaw: String = ToolHTTPMethod.post.rawValue,
        remoteHeadersData: Data = Data(),
        remoteTimeout: Double = 30
    ) {
        self.id = id
        self.name = name
        self.toolDescription = toolDescription
        self.sourceRaw = sourceRaw
        self.parametersSchema = parametersSchema
        self.isEnabled = isEnabled
        self.remoteEndpoint = remoteEndpoint
        self.remoteMethodRaw = remoteMethodRaw
        self.remoteHeadersData = remoteHeadersData
        self.remoteTimeout = remoteTimeout
    }

    var source: ToolSource {
        get { ToolSource(rawValue: sourceRaw) ?? .local }
        set { sourceRaw = newValue.rawValue }
    }

    var remoteMethod: ToolHTTPMethod {
        get { ToolHTTPMethod(rawValue: remoteMethodRaw) ?? .post }
        set { remoteMethodRaw = newValue.rawValue }
    }

    var remoteHeaders: [String: String] {
        get { (try? JSONDecoder().decode([String: String].self, from: remoteHeadersData)) ?? [:] }
        set { remoteHeadersData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }
}

// MARK: - 提示词模板实体

@available(iOS 17.0, *)
@Model
final class PromptTemplateEntity {
    @Attribute(.unique) var id: UUID
    var title: String
    var content: String
    var isBuiltIn: Bool
    var sortIndex: Int

    init(
        id: UUID = UUID(),
        title: String = "",
        content: String = "",
        isBuiltIn: Bool = false,
        sortIndex: Int = 0
    ) {
        self.id = id
        self.title = title
        self.content = content
        self.isBuiltIn = isBuiltIn
        self.sortIndex = sortIndex
    }
}

// MARK: - Schema 版本与迁移计划

/// 当前 schema 版本。后续结构变更新增 VersionedSchema 并在迁移计划登记阶段。
@available(iOS 17.0, *)
enum ISHSchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    static var models: [any PersistentModel.Type] {
        [SessionEntity.self, MessageEntity.self, ModelPresetEntity.self,
         ToolDefinitionEntity.self, PromptTemplateEntity.self]
    }
}

/// 迁移计划骨架。新增带默认值的属性由 SwiftData 自动轻量迁移处理；
/// 未来若有字段删除/重命名等复杂变更，在此追加 VersionedSchema 与 MigrationStage。
@available(iOS 17.0, *)
enum ISHMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [ISHSchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}
