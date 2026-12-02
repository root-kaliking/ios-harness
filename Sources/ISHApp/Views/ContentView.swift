//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI
import UIKit

/// 根导航：TabView 承载四个主 Tab，每个 Tab 内嵌 NavigationStack。
/// 模型配置、密钥管理、工具编辑、全局设置、关于页从「设置」Tab 或会话页 Present 进入。
struct ContentView: View {
    @EnvironmentObject private var appState: AppState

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
        .task {
            // 进入主界面即触发一次（内部有 24h 节流），随后每小时检查一次。
            await appState.refreshPricesIfNeeded()
            // iCloud 会话合并（开关开启且可用时）。
            appState.mergeFromiCloudIfNeeded()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3600 * 1_000_000_000)
                await appState.refreshPricesIfNeeded()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            // 回到前台时检查一次，覆盖 App 在后台跨天的场景。
            Task { await appState.refreshPricesIfNeeded() }
            // Share Extension 写入的待处理内容。
            appState.drainSharedPayloads()
        }
        .onAppear {
            appState.drainSharedPayloads()
        }
        // 外部分享确认弹窗放在根层：任意 tab 都能弹出。
        .alert("从外部打开", isPresented: Binding(
            get: { appState.incomingShare != nil },
            set: { if !$0 { appState.dismissShare() } }
        )) {
            Button("取消", role: .cancel) { appState.dismissShare() }
            Button("新建会话") {
                if let payload = appState.incomingShare {
                    appState.acceptShareAsNewSession(payload)
                }
            }
        } message: {
            Text(appState.incomingShare?.composedText ?? "")
        }
    }
}

#Preview {
    ContentView()
        .environmentObject(AppState())
}
