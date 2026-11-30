//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation
import SwiftData

/// iOS 17+ 存储实现：用 SwiftData 持久化，实体与 Codable struct 双向转换。
@available(iOS 17.0, *)
final class SwiftDataStore: SessionStoring {
    private let container: ModelContainer
    private let context: ModelContext

    init() {
        let schema = Schema(versionedSchema: ISHSchemaV1.self)
        do {
            container = try ModelContainer(
                for: schema,
                migrationPlan: ISHMigrationPlan.self,
                configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
            )
        } catch {
            // 容器创建失败时退化为内存容器，保证 App 不崩溃
            container = try! ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        }
        context = ModelContext(container)
    }

    // MARK: - 会话

    func fetchSessions() throws -> [ChatSession] {
        let descriptor = FetchDescriptor<SessionEntity>(
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        do {
            let entities = try context.fetch(descriptor)
            return entities.map { entity in
                let messages = entity.messages
                    .sorted { $0.createdAt < $1.createdAt }
                    .map { ChatMessage(
                        id: $0.id,
                        role: $0.role,
                        content: $0.content,
                        createdAt: $0.createdAt,
                        branchID: $0.branchID,
                        replyToID: $0.replyToID,
                        toolCalls: $0.toolCalls,
                        toolCallID: $0.toolCallID,
                        toolName: $0.toolName,
                        imageAttachments: $0.imageAttachments,
                        usage: $0.usage
                    ) }
                return ChatSession(
                    id: entity.id,
                    title: entity.title,
                    createdAt: entity.createdAt,
                    updatedAt: entity.updatedAt,
                    isArchived: entity.isArchived,
                    modelPresetID: entity.modelPresetID,
                    messages: messages
                )
            }
        } catch {
            throw StoreError.ioFailure(error)
        }
    }

    func upsertSessions(_ sessions: [ChatSession]) throws {
        do {
            let descriptor = FetchDescriptor<SessionEntity>()
            let existing = try context.fetch(descriptor)
            let incomingIDs = Set(sessions.map { $0.id })

            for entity in existing where !incomingIDs.contains(entity.id) {
                context.delete(entity)
            }

            for session in sessions {
                let entity: SessionEntity
                if let found = existing.first(where: { $0.id == session.id }) {
                    entity = found
                } else {
                    entity = SessionEntity(id: session.id)
                    context.insert(entity)
                }
                entity.title = session.title
                entity.createdAt = session.createdAt
                entity.updatedAt = session.updatedAt
                entity.isArchived = session.isArchived
                entity.modelPresetID = session.modelPresetID

                // 消息以会话为单位整体同步：删除旧消息再按 DTO 重建
                for old in entity.messages {
                    context.delete(old)
                }
                entity.messages = session.messages.map { message in
                    let messageEntity = MessageEntity(
                        id: message.id,
                        roleRaw: message.role.rawValue,
                        content: message.content,
                        createdAt: message.createdAt,
                        branchID: message.branchID,
                        toolCallID: message.toolCallID,
                        toolName: message.toolName,
                        replyToID: message.replyToID,
                        session: entity
                    )
                    messageEntity.toolCalls = message.toolCalls
                    messageEntity.imageAttachments = message.imageAttachments
                    messageEntity.usage = message.usage
                    context.insert(messageEntity)
                    return messageEntity
                }
            }
            try context.save()
        } catch {
            throw StoreError.ioFailure(error)
        }
    }

    func deleteSession(id: UUID) throws {
        do {
            let descriptor = FetchDescriptor<SessionEntity>(predicate: #Predicate { $0.id == id })
            if let entity = try context.fetch(descriptor).first {
                context.delete(entity)
                try context.save()
            }
        } catch {
            throw StoreError.ioFailure(error)
        }
    }

    // MARK: - 模型预设

    func fetchPresets() throws -> [ModelPreset] {
        let descriptor = FetchDescriptor<ModelPresetEntity>()
        do {
            return try context.fetch(descriptor).map { entity in
                ModelPreset(
                    id: entity.id,
                    name: entity.name,
                    apiProtocol: entity.apiProtocol,
                    baseURL: entity.baseURL,
                    modelName: entity.modelName,
                    keychainKey: entity.keychainKey,
                    customHeaders: entity.customHeaders,
                    connectTimeout: entity.connectTimeout,
                    readTimeout: entity.readTimeout,
                    contextWindowTokens: entity.contextWindowTokens
                )
            }
        } catch {
            throw StoreError.ioFailure(error)
        }
    }

    func upsertPresets(_ presets: [ModelPreset]) throws {
        do {
            let descriptor = FetchDescriptor<ModelPresetEntity>()
            let existing = try context.fetch(descriptor)
            let incomingIDs = Set(presets.map { $0.id })
            for entity in existing where !incomingIDs.contains(entity.id) {
                context.delete(entity)
            }
            for preset in presets {
                let entity: ModelPresetEntity
                if let found = existing.first(where: { $0.id == preset.id }) {
                    entity = found
                } else {
                    entity = ModelPresetEntity(id: preset.id)
                    context.insert(entity)
                }
                entity.name = preset.name
                entity.apiProtocol = preset.apiProtocol
                entity.baseURL = preset.baseURL
                entity.modelName = preset.modelName
                entity.keychainKey = preset.keychainKey
                entity.customHeaders = preset.customHeaders
                entity.connectTimeout = preset.connectTimeout
                entity.readTimeout = preset.readTimeout
                entity.contextWindowTokens = preset.contextWindowTokens
            }
            try context.save()
        } catch {
            throw StoreError.ioFailure(error)
        }
    }

    // MARK: - 工具定义

    func fetchTools() throws -> [ToolDefinition] {
        let descriptor = FetchDescriptor<ToolDefinitionEntity>()
        do {
            return try context.fetch(descriptor).map { entity in
                ToolDefinition(
                    id: entity.id,
                    name: entity.name,
                    toolDescription: entity.toolDescription,
                    source: entity.source,
                    parametersSchema: entity.parametersSchema,
                    isEnabled: entity.isEnabled,
                    remoteEndpoint: entity.remoteEndpoint,
                    remoteMethod: entity.remoteMethod,
                    remoteHeaders: entity.remoteHeaders,
                    remoteTimeout: entity.remoteTimeout
                )
            }
        } catch {
            throw StoreError.ioFailure(error)
        }
    }

    func upsertTools(_ tools: [ToolDefinition]) throws {
        do {
            let descriptor = FetchDescriptor<ToolDefinitionEntity>()
            let existing = try context.fetch(descriptor)
            let incomingIDs = Set(tools.map { $0.id })
            for entity in existing where !incomingIDs.contains(entity.id) {
                context.delete(entity)
            }
            for tool in tools {
                let entity: ToolDefinitionEntity
                if let found = existing.first(where: { $0.id == tool.id }) {
                    entity = found
                } else {
                    entity = ToolDefinitionEntity(id: tool.id)
                    context.insert(entity)
                }
                entity.name = tool.name
                entity.toolDescription = tool.toolDescription
                entity.source = tool.source
                entity.parametersSchema = tool.parametersSchema
                entity.isEnabled = tool.isEnabled
                entity.remoteEndpoint = tool.remoteEndpoint
                entity.remoteMethod = tool.remoteMethod
                entity.remoteHeaders = tool.remoteHeaders
                entity.remoteTimeout = tool.remoteTimeout
            }
            try context.save()
        } catch {
            throw StoreError.ioFailure(error)
        }
    }

    // MARK: - 系统提示词（用 UserDefaults 存单值，避免为单字段建实体）

    func fetchSystemPrompt() throws -> String? {
        UserDefaults.standard.string(forKey: "ish.system.prompt")
    }

    func saveSystemPrompt(_ prompt: String) throws {
        UserDefaults.standard.set(prompt, forKey: "ish.system.prompt")
    }

    // MARK: - 提示词模板

    func fetchPromptTemplates() throws -> [PromptTemplate] {
        let descriptor = FetchDescriptor<PromptTemplateEntity>(
            sortBy: [SortDescriptor(\.sortIndex, order: .forward)]
        )
        do {
            return try context.fetch(descriptor).map { entity in
                PromptTemplate(
                    id: entity.id,
                    title: entity.title,
                    content: entity.content,
                    isBuiltIn: entity.isBuiltIn
                )
            }
        } catch {
            throw StoreError.ioFailure(error)
        }
    }

    func upsertPromptTemplates(_ templates: [PromptTemplate]) throws {
        do {
            let descriptor = FetchDescriptor<PromptTemplateEntity>()
            let existing = try context.fetch(descriptor)
            let incomingIDs = Set(templates.map { $0.id })
            for entity in existing where !incomingIDs.contains(entity.id) {
                context.delete(entity)
            }
            for (index, template) in templates.enumerated() {
                let entity: PromptTemplateEntity
                if let found = existing.first(where: { $0.id == template.id }) {
                    entity = found
                } else {
                    entity = PromptTemplateEntity(id: template.id)
                    context.insert(entity)
                }
                entity.title = template.title
                entity.content = template.content
                entity.isBuiltIn = template.isBuiltIn
                entity.sortIndex = index
            }
            try context.save()
        } catch {
            throw StoreError.ioFailure(error)
        }
    }
}
