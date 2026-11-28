//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI

/// Xcode 16 / iOS 18 SDK 下，`.toolbar {}` 的两个重载（@ViewBuilder 与
/// @ToolbarContentBuilder）在复杂 View 中会被编译器误判为 ambiguous。
/// 这里提供一个只接受 ToolbarContent 的包装，参数类型明确从而消除歧义。
extension View {
    func ishToolbar<Content: ToolbarContent>(
        @ToolbarContentBuilder content: () -> Content
    ) -> some View {
        toolbar(content: content)
    }
}
