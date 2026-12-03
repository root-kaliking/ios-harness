//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI

@main
struct ISHApp: App {
    @StateObject private var appState = AppState()

    init() {
        // 最早时机安装崩溃捕获，尽量覆盖启动阶段的异常。
        CrashReporter.install()
        LogService.shared.info("ISH 启动", subsystem: "App")
    }

    var body: some Scene {
        WindowGroup {
            LaunchView()
                .environmentObject(appState)
                .environment(\.ishUIStyle, appState.uiStyle)
                .preferredColorScheme(appState.colorScheme)
                // URL Scheme：ish://new / chat?id= / share?text=&url=
                .onOpenURL { url in
                    appState.handleDeepLink(url)
                }
        }
    }
}
