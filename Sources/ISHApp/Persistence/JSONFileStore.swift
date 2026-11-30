//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation

/// iOS 16 fallback 存储：把各实体编码成 JSON 文件存到 Application Support。
/// 接口与 SwiftDataStore 完全一致，上层无感知。
final class JSONFileStore: SessionStoring {
    private let fileManager = FileManager.default
    private let directory: URL

    private enum FileName {
        static let sessions = "sessions.json"
        static let presets = "presets.json"
        static let tools = "tools.json"
        static let prompt = "system_prompt.json"
        static let promptTemplates = "prompt_templates.json"
    }

    init() {
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        directory = support.appendingPathComponent("ISH", isDirectory: true)
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    // MARK: - 会话

    func fetchSessions() throws -> [ChatSession] {
        try read([ChatSession].self, fileName: FileName.sessions) ?? []
    }

    func upsertSessions(_ sessions: [ChatSession]) throws {
        try write(sessions, fileName: FileName.sessions)
    }

    func deleteSession(id: UUID) throws {
        var all = try fetchSessions()
        all.removeAll { $0.id == id }
        try upsertSessions(all)
    }

    // MARK: - 模型预设

    func fetchPresets() throws -> [ModelPreset] {
        try read([ModelPreset].self, fileName: FileName.presets) ?? []
    }

    func upsertPresets(_ presets: [ModelPreset]) throws {
        try write(presets, fileName: FileName.presets)
    }

    // MARK: - 工具定义

    func fetchTools() throws -> [ToolDefinition] {
        try read([ToolDefinition].self, fileName: FileName.tools) ?? []
    }

    func upsertTools(_ tools: [ToolDefinition]) throws {
        try write(tools, fileName: FileName.tools)
    }

    // MARK: - 系统提示词

    func fetchSystemPrompt() throws -> String? {
        try read(String.self, fileName: FileName.prompt)
    }

    func saveSystemPrompt(_ prompt: String) throws {
        try write(prompt, fileName: FileName.prompt)
    }

    // MARK: - 提示词模板

    func fetchPromptTemplates() throws -> [PromptTemplate] {
        try read([PromptTemplate].self, fileName: FileName.promptTemplates) ?? []
    }

    func upsertPromptTemplates(_ templates: [PromptTemplate]) throws {
        try write(templates, fileName: FileName.promptTemplates)
    }

    // MARK: - 通用读写

    private func read<T: Decodable>(_ type: T.Type, fileName: String) throws -> T? {
        let url = directory.appendingPathComponent(fileName)
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        do {
            let data = try Data(contentsOf: url)
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw StoreError.corruptedData("\(fileName): \(error.localizedDescription)")
        }
    }

    private func write<T: Encodable>(_ value: T, fileName: String) throws {
        let url = directory.appendingPathComponent(fileName)
        do {
            let data = try JSONEncoder().encode(value)
            try data.write(to: url, options: .atomic)
        } catch {
            throw StoreError.ioFailure(error)
        }
    }
}
