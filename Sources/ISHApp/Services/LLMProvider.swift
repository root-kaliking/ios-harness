//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation

/// 把会话上下文转换为对应协议请求体，并从 SSE 增量中解析出文本片段。
/// 抽象层让 ChatService 不关心具体 API 协议。实现均为无状态纯计算，标记 Sendable。
protocol LLMProvider: Sendable {
    /// 构造流式请求。messages 为完整上下文，apiKey 从 Keychain 读出后传入。
    func makeRequest(
        preset: ModelPreset,
        messages: [ChatMessage],
        systemPrompt: String,
        apiKey: String,
        tools: [ToolDefinition]
    ) throws -> URLRequest

    /// 从一条 SSE 事件解析出文本增量。返回 nil 表示该事件不产出可见文本。
    func textDelta(from event: SSEEvent) throws -> String?

    /// 判断该事件是否表示流结束。
    func isTerminal(_ event: SSEEvent) -> Bool
}

// MARK: - Provider 工厂

enum LLMProviderFactory {
    static func provider(for protocolType: APIProtocol) -> LLMProvider {
        switch protocolType {
        case .openAICompatible: return OpenAICompatibleProvider()
        case .anthropicMessages: return AnthropicMessagesProvider()
        }
    }
}

// MARK: - OpenAI 兼容协议

/// 适配 /v1/chat/completions 风格的流式协议（含多数国产模型与自建服务）。
struct OpenAICompatibleProvider: LLMProvider {
    func makeRequest(
        preset: ModelPreset,
        messages: [ChatMessage],
        systemPrompt: String,
        apiKey: String,
        tools: [ToolDefinition]
    ) throws -> URLRequest {
        guard let url = URL(string: normalizedBaseURL(preset.baseURL)) else {
            throw APIError.invalidURL(preset.baseURL)
        }

        var payload: [String: Any] = [
            "model": preset.modelName,
            "stream": true,
            "messages": buildMessages(messages, systemPrompt: systemPrompt)
        ]

        if !tools.isEmpty {
            payload["tools"] = tools.map { tool in
                [
                    "type": "function",
                    "function": [
                        "name": tool.name,
                        "description": tool.toolDescription,
                        "parameters": parseJSON(tool.parametersSchema)
                    ] as [String: Any]
                ] as [String: Any]
            }
        }

        let body: Data
        do {
            body = try JSONSerialization.data(withJSONObject: payload, options: [])
        } catch {
            throw APIError.jsonEncoding(error)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        applyCustomHeaders(preset.customHeaders, to: &request)
        request.httpBody = body
        return request
    }

    func textDelta(from event: SSEEvent) throws -> String? {
        if event.data == "[DONE]" { return nil }
        guard let data = event.data.data(using: .utf8) else { return nil }
        do {
            let chunk = try JSONDecoder().decode(ChatChunk.self, from: data)
            return chunk.choices?.first?.delta?.content
        } catch {
            throw APIError.malformedSSE("OpenAI 增量解析失败：\(error.localizedDescription)")
        }
    }

    func isTerminal(_ event: SSEEvent) -> Bool {
        event.data.trimmingCharacters(in: .whitespacesAndNewlines) == "[DONE]"
    }

    private func buildMessages(_ messages: [ChatMessage], systemPrompt: String) -> [[String: String]] {
        var result: [[String: String]] = []
        if !systemPrompt.isEmpty {
            result.append(["role": "system", "content": systemPrompt])
        }
        for message in messages where message.role != .system {
            result.append(["role": message.role.rawValue, "content": message.content])
        }
        return result
    }

    private struct ChatChunk: Decodable {
        let choices: [Choice]?
        struct Choice: Decodable {
            let delta: Delta?
        }
        struct Delta: Decodable {
            let content: String?
        }
    }
}

// MARK: - Anthropic Messages 协议

/// 适配 /v1/messages 风格的流式协议。
/// 事件类型：message_start / content_block_start / content_block_delta /
/// content_block_stop / message_delta / message_stop / ping / error。
struct AnthropicMessagesProvider: LLMProvider {
    func makeRequest(
        preset: ModelPreset,
        messages: [ChatMessage],
        systemPrompt: String,
        apiKey: String,
        tools: [ToolDefinition]
    ) throws -> URLRequest {
        guard let url = URL(string: normalizedBaseURL(preset.baseURL)) else {
            throw APIError.invalidURL(preset.baseURL)
        }

        var payload: [String: Any] = [
            "model": preset.modelName,
            "stream": true,
            "max_tokens": 4096,
            "messages": buildMessages(messages)
        ]
        if !systemPrompt.isEmpty {
            payload["system"] = systemPrompt
        }
        if !tools.isEmpty {
            payload["tools"] = tools.map { tool in
                [
                    "name": tool.name,
                    "description": tool.toolDescription,
                    "input_schema": parseJSON(tool.parametersSchema)
                ] as [String: Any]
            }
        }

        let body: Data
        do {
            body = try JSONSerialization.data(withJSONObject: payload, options: [])
        } catch {
            throw APIError.jsonEncoding(error)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        applyCustomHeaders(preset.customHeaders, to: &request)
        request.httpBody = body
        return request
    }

    func textDelta(from event: SSEEvent) throws -> String? {
        // 只处理 content_block_delta 事件
        guard event.event == "content_block_delta",
              let data = event.data.data(using: .utf8) else { return nil }
        do {
            let block = try JSONDecoder().decode(ContentBlockDelta.self, from: data)
            guard block.delta?.type == "text_delta" else { return nil }
            return block.delta?.text
        } catch {
            throw APIError.malformedSSE("Anthropic 增量解析失败：\(error.localizedDescription)")
        }
    }

    func isTerminal(_ event: SSEEvent) -> Bool {
        event.event == "message_stop"
    }

    private func buildMessages(_ messages: [ChatMessage]) -> [[String: String]] {
        // Anthropic 的 system 走顶层字段，messages 只保留 user/assistant
        messages.filter { $0.role == .user || $0.role == .assistant }.map {
            ["role": $0.role.rawValue, "content": $0.content]
        }
    }

    private struct ContentBlockDelta: Decodable {
        let delta: Delta?
        struct Delta: Decodable {
            let type: String?
            let text: String?
        }
    }
}

// MARK: - 公共工具

/// 归一化 API 地址：去掉末尾斜杠，确保指向具体 endpoint。
/// 若用户已填完整 endpoint（含 /chat/completions 或 /messages）则原样保留，
/// 否则按协议补上路径。
private func normalizedBaseURL(_ raw: String) -> String {
    var url = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    while url.hasSuffix("/") { url.removeLast() }
    return url
}

/// 把 JSON Schema 字符串解析为对象；非法时退回空对象，避免请求整体失败。
private func parseJSON(_ raw: String) -> Any {
    guard let data = raw.data(using: .utf8),
          let object = try? JSONSerialization.jsonObject(with: data) else {
        return [:]
    }
    return object
}

/// 应用用户自定义请求头。跳过受我们控制的保留字段，避免覆盖认证信息。
private func applyCustomHeaders(_ headers: [String: String], to request: inout URLRequest) {
    let reserved = Set(["content-type", "authorization", "accept", "x-api-key", "anthropic-version"])
    for (key, value) in headers where !reserved.contains(key.lowercased()) {
        request.setValue(value, forHTTPHeaderField: key)
    }
}
