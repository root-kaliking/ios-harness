//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation

/// 输入框快捷指令模板。
struct PromptTemplate: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var title: String
    var content: String
    var isBuiltIn: Bool

    init(id: UUID = UUID(), title: String, content: String, isBuiltIn: Bool = false) {
        self.id = id
        self.title = title
        self.content = content
        self.isBuiltIn = isBuiltIn
    }

    /// 内置模板。骨架阶段提供静态数据，后续接入持久化允许用户增删改。
    static let builtIns: [PromptTemplate] = [
        PromptTemplate(title: "代码审查", content: "请审查以下代码，指出潜在问题并给出改进建议：\n", isBuiltIn: true),
        PromptTemplate(title: "翻译", content: "请将以下内容翻译成中文：\n", isBuiltIn: true),
        PromptTemplate(title: "解释", content: "请用通俗易懂的语言解释以下概念：\n", isBuiltIn: true)
    ]
}
