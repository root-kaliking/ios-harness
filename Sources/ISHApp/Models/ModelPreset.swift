//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation

/// API 协议类型。首期支持 OpenAI 兼容与 Anthropic Messages 两种。
enum APIProtocol: String, Codable, CaseIterable, Identifiable, Sendable {
    case openAICompatible
    case anthropicMessages

    var id: String { rawValue }

    var title: String {
        switch self {
        case .openAICompatible: return "OpenAI 兼容"
        case .anthropicMessages: return "Anthropic Messages"
        }
    }
}

/// 模型预设：一个可切换的后端配置（地址 / 模型名 / 密钥引用 / 超时 / 请求头）。
/// 密钥不直接存明文，只存 Keychain 中的键名引用（keychainKey）。
struct ModelPreset: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var name: String
    var apiProtocol: APIProtocol
    var baseURL: String
    var modelName: String
    var keychainKey: String?
    var customHeaders: [String: String]
    var connectTimeout: TimeInterval
    var readTimeout: TimeInterval

    init(
        id: UUID = UUID(),
        name: String = "新预设",
        apiProtocol: APIProtocol = .openAICompatible,
        baseURL: String = "",
        modelName: String = "",
        keychainKey: String? = nil,
        customHeaders: [String: String] = [:],
        connectTimeout: TimeInterval = 10,
        readTimeout: TimeInterval = 120
    ) {
        self.id = id
        self.name = name
        self.apiProtocol = apiProtocol
        self.baseURL = baseURL
        self.modelName = modelName
        self.keychainKey = keychainKey
        self.customHeaders = customHeaders
        self.connectTimeout = connectTimeout
        self.readTimeout = readTimeout
    }
}
