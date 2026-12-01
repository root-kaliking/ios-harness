//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation

/// 会话标题自动生成服务。
/// 首条用户消息发出后，用一个轻量的非流式请求让模型总结短标题；
/// 失败时由调用方回退到「首条消息截断」，绝不影响主对话流。
enum TitleGeneratorService {
    /// 标题生成专用系统提示词：要求极短、无引号、单行。
    private static let instruction =
        "请用不超过 12 个字为下面的对话生成一个简短标题，只输出标题本身，不要引号、标点或解释。"

    /// 触发生成的最小用户消息长度：太短的寒暄不值得额外请求。
    private static let minimumLength = 4

    /// 生成标题。返回 nil 表示内容太短不生成，或失败需回退。
    static func generate(
        preset: ModelPreset,
        apiKey: String,
        firstUserText: String
    ) async -> String? {
        let text = firstUserText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= minimumLength else { return nil }

        do {
            let provider = LLMProviderFactory.provider(for: preset.apiProtocol)
            var payload: [String: Any] = [
                "model": preset.modelName,
                "stream": false,
                "messages": [
                    ["role": "system", "content": instruction],
                    ["role": "user", "content": text]
                ]
            ]
            // Anthropic 的 system 走顶层字段，且要求 max_tokens。
            if preset.apiProtocol == .anthropicMessages {
                payload.removeValue(forKey: "messages")
                payload["system"] = instruction
                payload["max_tokens"] = 48
                payload["messages"] = [["role": "user", "content": text]]
            } else {
                payload["max_tokens"] = 48
            }
            let body = try JSONSerialization.data(withJSONObject: payload)
            let request = try makeRequest(preset: preset, apiKey: apiKey, body: body)

            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = min(max(preset.connectTimeout, 5), 15)
            config.timeoutIntervalForResource = min(max(preset.readTimeout, 15), 30)
            let session = URLSession(configuration: config)
            defer { session.invalidateAndCancel() }

            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse,
               !(200..<300).contains(http.statusCode) {
                LogService.shared.warning(
                    "标题生成返回 \(http.statusCode)", subsystem: "Title"
                )
                return nil
            }
            guard let title = provider.title(from: data), !title.isEmpty else {
                return nil
            }
            return sanitize(title)
        } catch {
            LogService.shared.warning(
                "标题生成失败: \(error.localizedDescription)", subsystem: "Title"
            )
            return nil
        }
    }

    /// 回退标题：取首条消息前缀，去掉换行，限制长度。
    static func fallback(from text: String) -> String {
        let cleaned = text
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "新会话" }
        return String(cleaned.prefix(24))
    }

    /// 清洗模型返回的标题：取第一行、去引号、限长。
    private static func sanitize(_ raw: String) -> String {
        var title = raw
            .components(separatedBy: .newlines).first ?? raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
        title = title.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”「」"))
        title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? "" : String(title.prefix(24))
    }

    private static func makeRequest(
        preset: ModelPreset,
        apiKey: String,
        body: Data
    ) throws -> URLRequest {
        let base = preset.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: base) else {
            throw APIError.invalidURL(preset.baseURL)
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if preset.apiProtocol == .anthropicMessages {
            request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        } else {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        let reserved = Set(["content-type", "authorization", "accept", "x-api-key", "anthropic-version"])
        for (key, value) in preset.customHeaders where !reserved.contains(key.lowercased()) {
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.httpBody = body
        return request
    }
}
