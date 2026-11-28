//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI

/// 主题偏好。使用 String rawValue 便于 UserDefaults 持久化。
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
/// 骨架与流式阶段：主题走 UserDefaults，模型预设/系统提示词为内存态；
/// 会话持久化阶段将把预设、会话等迁移到 SwiftData。
final class AppState: ObservableObject {
    @Published var theme: ThemePreference {
        didSet { UserDefaults.standard.set(theme.rawValue, forKey: Self.themeKey) }
    }

    /// 模型预设（内存态，持久化阶段迁移到 SwiftData）。
    @Published var presets: [ModelPreset]
    @Published var selectedPresetID: UUID?
    @Published var systemPrompt: String

    /// 启动时展示启动视图的秒数；0 表示跳过。
    let launchDuration: Double = 0.8

    private static let themeKey = "ish.theme.preference"
    private static let systemPromptKey = "ish.system.prompt"

    init() {
        let raw = UserDefaults.standard.string(forKey: Self.themeKey) ?? ""
        self.theme = ThemePreference(rawValue: raw) ?? .system
        self.systemPrompt = UserDefaults.standard.string(forKey: Self.systemPromptKey)
            ?? "你是一个有帮助的 AI 助手。"

        let defaultPreset = ModelPreset(
            name: "示例预设",
            apiProtocol: .openAICompatible,
            baseURL: "https://api.example.com/v1/chat/completions",
            modelName: "example-model"
        )
        self.presets = [defaultPreset]
        self.selectedPresetID = defaultPreset.id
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

    func saveSystemPrompt(_ prompt: String) {
        systemPrompt = prompt
        UserDefaults.standard.set(prompt, forKey: Self.systemPromptKey)
    }

    func upsertPreset(_ preset: ModelPreset) {
        if let index = presets.firstIndex(where: { $0.id == preset.id }) {
            presets[index] = preset
        } else {
            presets.append(preset)
        }
        selectedPresetID = preset.id
    }

    func removePreset(id: UUID) {
        presets.removeAll { $0.id == id }
        if selectedPresetID == id {
            selectedPresetID = presets.first?.id
        }
    }
}
