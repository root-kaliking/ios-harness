//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation

/// 一条 SSE 事件里解析出的工具调用增量。
/// index 用于同一响应里的并行调用对齐；id/name 只在首片出现，arguments 分片拼接。
struct ToolCallDelta: Sendable {
    let index: Int
    let id: String?
    let name: String?
    let argumentsFragment: String?
}

/// 跨 SSE 事件累积工具调用片段，流结束时产出完整的 ToolCall 列表。
struct ToolCallCollector {
    private var slots: [Int: (id: String, name: String, args: String)] = [:]

    mutating func collect(_ deltas: [ToolCallDelta]) {
        for d in deltas {
            var cur = slots[d.index] ?? (id: "", name: "", args: "")
            if let v = d.id, !v.isEmpty { cur.id = v }
            if let v = d.name, !v.isEmpty { cur.name = v }
            if let v = d.argumentsFragment { cur.args += v }
            slots[d.index] = cur
        }
    }

    /// 按 index 排序保证输出顺序稳定；缺失 name 的片段丢弃（视为无效调用）。
    func finish() -> [ToolCall] {
        slots.keys.sorted().compactMap { idx in
            guard let cur = slots[idx], !cur.name.isEmpty else { return nil }
            return ToolCall(
                id: cur.id.isEmpty ? UUID().uuidString : cur.id,
                name: cur.name,
                arguments: cur.args.isEmpty ? "{}" : cur.args
            )
        }
    }
}

/// 把会话上下文转换为对应协议请求体，并从 SSE 增量中解析文本片段与工具调用。
/// 实现均为无状态纯计算，标记 Sendable。
protocol LLMProvider: Sendable {
    func makeRequest(
        preset: ModelPreset,
        messages: [ChatMessage],
        systemPrompt: String,
        apiKey: String,
        tools: [ToolDefinition]
    ) throws -> URLRequest

    /// 从一条 SSE 事件解析出文本增量。返回 nil 表示该事件不产出可见文本。
    func textDelta(from event: SSEEvent) throws -> String?

    /// 从一条 SSE 事件解析出工具调用增量（可能为空数组）。
    func toolCallDeltas(from event: SSEEvent) throws -> [ToolCallDelta]

    /// 从一条 SSE 事件解析出 token 用量增量；无用量信息返回 nil。
    func usageDelta(from event: SSEEvent) throws -> TokenUsage?

    /// 判断该事件是否表示流结束。
    func isTerminal(_ event: SSEEvent) -> Bool

    /// 从「非流式」完整响应中解析出正文文本，供标题生成等轻量请求使用。
    func title(from data: Data) -> String?
}

/// 非流式正文解析的默认实现：同时兼容 OpenAI(choices[0].message.content)
/// 与 Anthropic(content[0].text) 两种响应结构，省去各 Provider 重复实现。
extension LLMProvider {
    func title(from data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data),
              let object = json as? [String: Any] else {
            return nil
        }
        // OpenAI Compatible
        if let choices = object["choices"] as? [[String: Any]],
           let message = choices.first?["message"] as? [String: Any],
           let content = message["content"] as? String {
            return content
        }
        // Anthropic Messages
        if let blocks = object["content"] as? [[String: Any]] {
            let text = blocks.compactMap { $0["text"] as? String }.joined()
            return text.isEmpty ? nil : text
        }
        return nil
    }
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

/// 适配 /v1/chat/completions 风格的流式协议。
struct OpenAICompatibleProvider: LLMProvider {
    func makeRequest(
        preset: ModelPreset,
        messages: [ChatMessage],
        systemPrompt: String,
        apiKey: String,
        tools: [ToolDefinition]
    ) throws -> URLRequest {
        guard let url = URL(string: normalizedBaseURL(preset.baseURL, protocolType: .openAICompatible)) else {
            throw APIError.invalidURL(preset.baseURL)
        }

        var payload: [String: Any] = [
            "model": preset.modelName,
            "stream": true,
            "messages": buildMessages(messages, systemPrompt: systemPrompt),
            // 要求 OpenAI 兼容服务在流末帧带上 usage；不支持的服务会忽略该字段。
            "stream_options": ["include_usage": true] as [String: Any]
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

    func toolCallDeltas(from event: SSEEvent) throws -> [ToolCallDelta] {
        if event.data == "[DONE]" { return [] }
        guard let data = event.data.data(using: .utf8) else { return [] }
        do {
            let chunk = try JSONDecoder().decode(ChatChunk.self, from: data)
            guard let wires = chunk.choices?.first?.delta?.toolCalls else { return [] }
            return wires.map {
                ToolCallDelta(
                    index: $0.index,
                    id: $0.id,
                    name: $0.function?.name,
                    argumentsFragment: $0.function?.arguments
                )
            }
        } catch {
            throw APIError.malformedSSE("OpenAI 工具调用解析失败：\(error.localizedDescription)")
        }
    }

    func usageDelta(from event: SSEEvent) throws -> TokenUsage? {
        if event.data == "[DONE]" { return nil }
        guard let data = event.data.data(using: .utf8) else { return nil }
        do {
            let chunk = try JSONDecoder().decode(UsageChunk.self, from: data)
            guard let usage = chunk.usage else { return nil }
            return TokenUsage(
                promptTokens: usage.promptTokens ?? 0,
                completionTokens: usage.completionTokens ?? 0
            )
        } catch {
            // 普通增量帧不含 usage，解码失败属正常，静默忽略。
            return nil
        }
    }

    func isTerminal(_ event: SSEEvent) -> Bool {
        event.data.trimmingCharacters(in: .whitespacesAndNewlines) == "[DONE]"
    }

    private struct UsageChunk: Decodable {
        let usage: Usage?
        struct Usage: Decodable {
            let promptTokens: Int?
            let completionTokens: Int?
            enum CodingKeys: String, CodingKey {
                case promptTokens = "prompt_tokens"
                case completionTokens = "completion_tokens"
            }
        }
    }

    private func buildMessages(_ messages: [ChatMessage], systemPrompt: String) -> [[String: Any]] {
        var result: [[String: Any]] = []
        if !systemPrompt.isEmpty {
            result.append(["role": "system", "content": systemPrompt])
        }
        for message in messages where message.role != .system {
            result.append(message.openAIPayload)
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
            let toolCalls: [ToolCallWire]?
            enum CodingKeys: String, CodingKey { case content, toolCalls = "tool_calls" }
        }
        struct ToolCallWire: Decodable {
            let index: Int
            let id: String?
            let function: Function?
            struct Function: Decodable {
                let name: String?
                let arguments: String?
            }
        }
    }
}

// MARK: - Anthropic Messages 协议

/// 适配 /v1/messages 风格的流式协议。
struct AnthropicMessagesProvider: LLMProvider {
    func makeRequest(
        preset: ModelPreset,
        messages: [ChatMessage],
        systemPrompt: String,
        apiKey: String,
        tools: [ToolDefinition]
    ) throws -> URLRequest {
        guard let url = URL(string: normalizedBaseURL(preset.baseURL, protocolType: .anthropicMessages)) else {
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

    func toolCallDeltas(from event: SSEEvent) throws -> [ToolCallDelta] {
        guard let data = event.data.data(using: .utf8) else { return [] }
        do {
            if event.event == "content_block_start" {
                let start = try JSONDecoder().decode(ContentBlockStart.self, from: data)
                guard start.contentBlock?.type == "tool_use" else { return [] }
                return [ToolCallDelta(
                    index: start.index,
                    id: start.contentBlock?.id,
                    name: start.contentBlock?.name,
                    argumentsFragment: nil
                )]
            }
            if event.event == "content_block_delta" {
                let delta = try JSONDecoder().decode(ContentBlockDelta.self, from: data)
                guard delta.delta?.type == "input_json_delta" else { return [] }
                return [ToolCallDelta(
                    index: delta.index,
                    id: nil,
                    name: nil,
                    argumentsFragment: delta.delta?.partialJSON
                )]
            }
            return []
        } catch {
            throw APIError.malformedSSE("Anthropic 工具调用解析失败：\(error.localizedDescription)")
        }
    }

    func usageDelta(from event: SSEEvent) throws -> TokenUsage? {
        guard let data = event.data.data(using: .utf8) else { return nil }
        do {
            if event.event == "message_start" {
                let start = try JSONDecoder().decode(MessageStartUsage.self, from: data)
                if let input = start.message?.usage?.inputTokens {
                    return TokenUsage(promptTokens: input, completionTokens: 0)
                }
            } else if event.event == "message_delta" {
                let delta = try JSONDecoder().decode(MessageDeltaUsage.self, from: data)
                if let output = delta.usage?.outputTokens {
                    return TokenUsage(promptTokens: 0, completionTokens: output)
                }
            }
            return nil
        } catch {
            return nil
        }
    }

    func isTerminal(_ event: SSEEvent) -> Bool {
        event.event == "message_stop"
    }

    private struct MessageStartUsage: Decodable {
        let message: Message?
        struct Message: Decodable {
            let usage: Usage?
        }
        struct Usage: Decodable {
            let inputTokens: Int?
            enum CodingKeys: String, CodingKey { case inputTokens = "input_tokens" }
        }
    }

    private struct MessageDeltaUsage: Decodable {
        let usage: Usage?
        struct Usage: Decodable {
            let outputTokens: Int?
            enum CodingKeys: String, CodingKey { case outputTokens = "output_tokens" }
        }
    }

    private func buildMessages(_ messages: [ChatMessage]) -> [[String: Any]] {
        // Anthropic 的 system 走顶层字段；tool_result 必须放在 user 角色的 content 数组里。
        messages.compactMap { message in
            switch message.role {
            case .user, .assistant:
                return message.anthropicPayload
            case .tool:
                return [
                    "role": "user",
                    "content": [[
                        "type": "tool_result",
                        "tool_use_id": message.toolCallID ?? "",
                        "content": message.content
                    ]]
                ] as [String: Any]
            case .system:
                return nil
            }
        }
    }

    private struct ContentBlockStart: Decodable {
        let type: String
        let index: Int
        let contentBlock: ContentBlock?
        enum CodingKeys: String, CodingKey { case type, index, contentBlock = "content_block" }
        struct ContentBlock: Decodable {
            let type: String
            let id: String?
            let name: String?
        }
    }

    private struct ContentBlockDelta: Decodable {
        let type: String?
        let index: Int
        let delta: Delta?
        struct Delta: Decodable {
            let type: String?
            let text: String?
            let partialJSON: String?
            enum CodingKeys: String, CodingKey { case type, text, partialJSON = "partial_json" }
        }
    }
}

// MARK: - 公共工具

/// 消息 → 协议请求体。各协议分别构造，覆盖文本、图片与工具调用。
private extension ChatMessage {
    /// OpenAI /v1/chat/completions 风格。
    var openAIPayload: [String: Any] {
        switch role {
        case .tool:
            return [
                "role": "tool",
                "tool_call_id": toolCallID ?? "",
                "content": content
            ]
        case .assistant:
            var payload: [String: Any] = ["role": "assistant", "content": content]
            if let calls = toolCalls, !calls.isEmpty {
                payload["tool_calls"] = calls.map { call in
                    [
                        "id": call.id,
                        "type": "function",
                        "function": ["name": call.name, "arguments": call.arguments]
                    ] as [String: Any]
                }
            }
            return payload
        case .user:
            // 带图片时 content 改为多模态数组，图片用 base64 data URI。
            if let images = imageAttachments, !images.isEmpty {
                var parts: [[String: Any]] = []
                if !content.isEmpty {
                    parts.append(["type": "text", "text": content])
                }
                for image in images {
                    parts.append([
                        "type": "image_url",
                        "image_url": ["url": "data:\(image.mimeType);base64,\(image.base64)"]
                    ])
                }
                return ["role": "user", "content": parts]
            }
            return ["role": "user", "content": content]
        case .system:
            return ["role": "system", "content": content]
        }
    }

    /// Anthropic /v1/messages 风格。assistant 的工具调用必须输出为 tool_use 内容块。
    var anthropicPayload: [String: Any] {
        switch role {
        case .assistant:
            var blocks: [[String: Any]] = []
            if !content.isEmpty {
                blocks.append(["type": "text", "text": content])
            }
            if let calls = toolCalls, !calls.isEmpty {
                for call in calls {
                    blocks.append([
                        "type": "tool_use",
                        "id": call.id,
                        "name": call.name,
                        "input": parseJSON(call.arguments)
                    ])
                }
            }
            if blocks.isEmpty {
                return ["role": "assistant", "content": content]
            }
            return ["role": "assistant", "content": blocks]
        case .user:
            if let images = imageAttachments, !images.isEmpty {
                var blocks: [[String: Any]] = []
                for image in images {
                    blocks.append([
                        "type": "image",
                        "source": [
                            "type": "base64",
                            "media_type": image.mimeType,
                            "data": image.base64
                        ]
                    ])
                }
                if !content.isEmpty {
                    blocks.append(["type": "text", "text": content])
                }
                return ["role": "user", "content": blocks]
            }
            return ["role": "user", "content": content]
        default:
            return ["role": role.rawValue, "content": content]
        }
    }
}

/// 归一化并按协议补全 API 地址。
/// 用户既可填完整 endpoint（.../v1/chat/completions），也可只填 base URL（.../v1），
/// 后者是 OpenAI / Anthropic 生态最常见的写法，代码自动补上缺失的 endpoint 路径。
func normalizedBaseURL(_ raw: String, protocolType: APIProtocol) -> String {
    var url = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    while url.hasSuffix("/") { url.removeLast() }
    guard var components = URLComponents(string: url) else { return url }

    let requiredSuffix: String
    switch protocolType {
    case .openAICompatible: requiredSuffix = "/chat/completions"
    case .anthropicMessages: requiredSuffix = "/messages"
    }
    let path = components.path
    if path.hasSuffix(requiredSuffix) { return components.string ?? url }

    // 已带 /v1 则直接追加 endpoint；根路径则补 /v1 + endpoint；其余路径追加 endpoint。
    if path.hasSuffix("/v1") {
        components.path = path + requiredSuffix
    } else if path.isEmpty || path == "/" {
        components.path = "/v1" + requiredSuffix
    } else {
        components.path = path + requiredSuffix
    }
    return components.string ?? url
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
