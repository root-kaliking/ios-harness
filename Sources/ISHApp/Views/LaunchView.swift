//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI

/// 启动页：纯 SwiftUI 实现，无 storyboard 依赖。
/// 短暂展示 Logo 后：首次启动进入 UI 风格选择页，否则淡出到主界面 ContentView。
struct LaunchView: View {
    @EnvironmentObject private var appState: AppState
    /// true = 已过 Logo 阶段，进入「主界面 或 风格选择」。
    @State private var isActive = false

    var body: some View {
        ZStack {
            if isActive {
                if appState.hasChosenUIStyle {
                    ContentView()
                        .environmentObject(appState)
                        .transition(.opacity)
                } else {
                    UIStyleChoiceView()
                        .environmentObject(appState)
                        .transition(.opacity)
                }
            } else {
                launchScreen
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: isActive)
        .task {
            guard appState.launchDuration > 0 else {
                isActive = true
                return
            }
            try? await Task.sleep(nanoseconds: UInt64(appState.launchDuration * 1_000_000_000))
            withAnimation { isActive = true }
        }
    }

    private var launchScreen: some View {
        VStack(spacing: 20) {
            Image(systemName: "terminal.fill")
                .font(.system(size: 64, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .symbolRenderingMode(.hierarchical)

            Text("ISH")
                .font(.system(.largeTitle, design: .rounded, weight: .bold))
                .foregroundStyle(.primary)

            Text("独立原生 iOS AI Agent 客户端")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemBackground))
        .ignoresSafeArea()
    }
}

#Preview {
    LaunchView()
        .environmentObject(AppState())
}
