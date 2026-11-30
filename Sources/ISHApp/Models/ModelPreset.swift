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
    /// 模型上下文窗口大小（token），供上下文裁剪使用。旧数据默认 128k。
    var contextWindowTokens: Int

    init(
        id: UUID = UUID(),
        name: String = "新预设",
        apiProtocol: APIProtocol = .openAICompatible,
        baseURL: String = "",
        modelName: String = "",
        keychainKey: String? = nil,
        customHeaders: [String: String] = [:],
        connectTimeout: TimeInterval = 10,
        readTimeout: TimeInterval = 120,
        contextWindowTokens: Int = 128_000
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
        self.contextWindowTokens = contextWindowTokens
    }

    /// 旧版持久化数据缺少 contextWindowTokens 时给出默认值，避免整体解码失败。
    enum CodingKeys: String, CodingKey {
        case id, name, apiProtocol, baseURL, modelName, keychainKey
        case customHeaders, connectTimeout, readTimeout, contextWindowTokens
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        apiProtocol = try c.decode(APIProtocol.self, forKey: .apiProtocol)
        baseURL = try c.decode(String.self, forKey: .baseURL)
        modelName = try c.decode(String.self, forKey: .modelName)
        keychainKey = try c.decodeIfPresent(String.self, forKey: .keychainKey)
        customHeaders = try c.decodeIfPresent([String: String].self, forKey: .customHeaders) ?? [:]
        connectTimeout = try c.decodeIfPresent(TimeInterval.self, forKey: .connectTimeout) ?? 10
        readTimeout = try c.decodeIfPresent(TimeInterval.self, forKey: .readTimeout) ?? 120
        contextWindowTokens = try c.decodeIfPresent(Int.self, forKey: .contextWindowTokens) ?? 128_000
    }
}
