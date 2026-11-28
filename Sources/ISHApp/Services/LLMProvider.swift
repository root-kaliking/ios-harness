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

/// 适配 /v1/chat/completions 风格的流式协议。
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

    func isTerminal(_ event: SSEEvent) -> Bool {
        event.data.trimmingCharacters(in: .whitespacesAndNewlines) == "[DONE]"
    }

    private func buildMessages(_ messages: [ChatMessage], systemPrompt: String) -> [[String: Any]] {
        var result: [[String: Any]] = []
        if !systemPrompt.isEmpty {
            result.append(["role": "system", "content": systemPrompt])
        }
        for message in messages where message.role != .system {
            result.append(message.protocolPayload)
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

    func isTerminal(_ event: SSEEvent) -> Bool {
        event.event == "message_stop"
    }

    private func buildMessages(_ messages: [ChatMessage]) -> [[String: Any]] {
        // Anthropic 的 system 走顶层字段；tool_result 必须放在 user 角色的 content 数组里。
        messages.compactMap { message in
            switch message.role {
            case .user, .assistant:
                return message.protocolPayload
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

/// 消息 → 协议请求体。assistant 带 tool_calls 时输出对应协议的调用数组。
private extension ChatMessage {
    var protocolPayload: [String: Any] {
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
        default:
            return ["role": role.rawValue, "content": content]
        }
    }
}

/// 归一化 API 地址：去掉末尾斜杠。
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
