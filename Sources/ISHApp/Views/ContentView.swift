//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI

/// 根导航：TabView 承载四个主 Tab，每个 Tab 内嵌 NavigationStack。
/// 模型配置、密钥管理、工具编辑、全局设置、关于页从「设置」Tab 或会话页 Present 进入。
struct ContentView: View {
    var body: some View {
        TabView {
            NavigationStack {
                SessionListView()
            }
            .tabItem {
                Label("会话", systemImage: "bubble.left.and.bubble.right")
            }

            NavigationStack {
                ModelConfigView()
            }
            .tabItem {
                Label("模型", systemImage: "cpu")
            }

            NavigationStack {
                ToolEditorView()
            }
            .tabItem {
                Label("工具", systemImage: "wrench.and.screwdriver")
            }

            NavigationStack {
                SettingsView()
            }
            .tabItem {
                Label("设置", systemImage: "gearshape")
            }
        }
    }
}

#Preview {
    ContentView()
        .environmentObject(AppState())
}
