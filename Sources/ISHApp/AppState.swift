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

/// 应用级共享状态。骨架阶段只放主题；后续阶段逐步接入会话、模型配置等。
final class AppState: ObservableObject {
    @Published var theme: ThemePreference {
        didSet { UserDefaults.standard.set(theme.rawValue, forKey: Self.themeKey) }
    }

    /// 启动时展示启动视图的秒数；0 表示跳过。
    let launchDuration: Double = 0.8

    private static let themeKey = "ish.theme.preference"

    init() {
        let raw = UserDefaults.standard.string(forKey: Self.themeKey) ?? ""
        self.theme = ThemePreference(rawValue: raw) ?? .system
    }

    var colorScheme: ColorScheme? {
        switch theme {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}
