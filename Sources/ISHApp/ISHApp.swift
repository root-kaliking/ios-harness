//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI

@main
struct ISHApp: App {
    @StateObject private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            LaunchView()
                .environmentObject(appState)
                .preferredColorScheme(appState.colorScheme)
        }
    }
}
