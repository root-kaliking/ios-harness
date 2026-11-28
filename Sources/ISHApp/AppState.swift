//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI

/// 主题偏好。使用 String rawValue 便于持久化。
enum ThemePreference: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
}

/// 应用级共享状态。
/// 数据源统一走 SessionStoring（iOS 17+ SwiftData / iOS 16 JSON 文件），
/// 密钥仍存 Keychain，不进入 Store。
@MainActor
final class AppState: ObservableObject {
    @Published var theme: ThemePreference {
        didSet { UserDefaults.standard.set(theme.rawValue, forKey: Self.themeKey) }
    }

    @Published var sessions: [ChatSession] = []
    @Published var presets: [ModelPreset] = []
    @Published var tools: [ToolDefinition] = []
    @Published var systemPrompt: String = ""
    @Published var selectedPresetID: UUID?
    @Published var loadError: String?

    /// 启动时展示启动视图的秒数；0 表示跳过。
    let launchDuration: Double = 0.8

    private let store: SessionStoring
    private static let themeKey = "ish.theme.preference"
    private static let seededKey = "ish.data.seeded.v1"

    init(store: SessionStoring? = nil) {
        self.store = store ?? StoreFactory.makeStore()
        let raw = UserDefaults.standard.string(forKey: Self.themeKey) ?? ""
        self.theme = ThemePreference(rawValue: raw) ?? .system

        load()
    }

    var colorScheme: ColorScheme? {
        switch theme {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var activePreset: ModelPreset? {
        presets.first { $0.id == selectedPresetID } ?? presets.first
    }

    // MARK: - 会话

    func createSession() -> ChatSession {
        let session = ChatSession()
        sessions.insert(session, at: 0)
        persistSessions()
        return session
    }

    func deleteSession(id: UUID) {
        sessions.removeAll { $0.id == id }
        try? store.deleteSession(id: id)
    }

    /// 批量删除。逐个调用 store 删除，保证 SwiftData 级联清理消息。
    func deleteSessions(ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        sessions.removeAll { ids.contains($0.id) }
        for id in ids {
            try? store.deleteSession(id: id)
        }
    }

    /// 批量归档 / 取消归档。
    func setArchived(_ archived: Bool, for ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let now = Date()
        for index in sessions.indices where ids.contains(sessions[index].id) {
            sessions[index].isArchived = archived
            sessions[index].updatedAt = now
        }
        persistSessions()
    }

    func updateSession(_ session: ChatSession) {
        guard let index = sessions.firstIndex(where: { $0.id == session.id }) else { return }
        sessions[index] = session
        persistSessions()
    }

    /// 供 ChatSessionContainer 写回消息：避免整体替换数组导致其他视图抖动。
    func updateMessages(_ messages: [ChatMessage], for sessionID: UUID) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        sessions[index].messages = messages
        sessions[index].updatedAt = Date()
        persistSessions()
    }

    // MARK: - 模型预设

    func upsertPreset(_ preset: ModelPreset) {
        if let index = presets.firstIndex(where: { $0.id == preset.id }) {
            presets[index] = preset
        } else {
            presets.append(preset)
        }
        selectedPresetID = preset.id
        try? store.upsertPresets(presets)
    }

    func removePreset(id: UUID) {
        presets.removeAll { $0.id == id }
        if selectedPresetID == id { selectedPresetID = presets.first?.id }
        try? store.upsertPresets(presets)
    }

    // MARK: - 工具

    func upsertTool(_ tool: ToolDefinition) {
        if let index = tools.firstIndex(where: { $0.id == tool.id }) {
            tools[index] = tool
        } else {
            tools.append(tool)
        }
        try? store.upsertTools(tools)
    }

    func removeTool(id: UUID) {
        tools.removeAll { $0.id == id }
        try? store.upsertTools(tools)
    }

    // MARK: - 加载与种子数据

    private func load() {
        do {
            sessions = try store.fetchSessions()
            presets = try store.fetchPresets()
            tools = try store.fetchTools()
            systemPrompt = try store.fetchSystemPrompt() ?? "你是一个有帮助的 AI 助手。"
            selectedPresetID = presets.first?.id

            // 首次启动写入种子数据
            if !UserDefaults.standard.bool(forKey: Self.seededKey) {
                seedIfNeeded()
                persistAll()
                UserDefaults.standard.set(true, forKey: Self.seededKey)
            }
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func seedIfNeeded() {
        if presets.isEmpty {
            presets = [ModelPreset(
                name: "示例预设",
                apiProtocol: .openAICompatible,
                baseURL: "https://api.example.com/v1/chat/completions",
                modelName: "example-model"
            )]
            selectedPresetID = presets.first?.id
        }
        if tools.isEmpty {
            tools = ToolDefinition.sampleData
        }
        if sessions.isEmpty {
            sessions = ChatSession.sampleData
        }
    }

    /// 导入会话后整体替换，并持久化。
    func replaceSessions(_ newSessions: [ChatSession]) {
        sessions = newSessions
        persistSessions()
    }

    /// 系统提示词写入（设置页编辑器保存时调用）。
    func saveSystemPrompt(_ prompt: String) {
        systemPrompt = prompt
        try? store.saveSystemPrompt(prompt)
    }

    // MARK: - 持久化辅助

    private func persistSessions() {
        try? store.upsertSessions(sessions)
    }

    private func persistAll() {
        try? store.upsertSessions(sessions)
        try? store.upsertPresets(presets)
        try? store.upsertTools(tools)
        try? store.saveSystemPrompt(systemPrompt)
    }
}
