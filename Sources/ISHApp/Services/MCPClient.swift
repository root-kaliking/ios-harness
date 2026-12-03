//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation

/// MCP 客户端（P4）：以 JSON-RPC 2.0 调用外部 MCP Server 的工具。
/// 采用 Streamable HTTP 的无状态调用方式：直接 POST tools/call，解析 result.content。
/// 大多数现代 MCP Server（含 Streamable HTTP transport）支持该方式；需要会话握手的
/// 老式实现可通过在 endpoint 上挂网关适配。
enum MCPClient {

    enum MCPError: LocalizedError {
        case invalidEndpoint(String)
        case httpStatus(Int)
        case rpcError(String)
        case emptyResult

        var errorDescription: String? {
            switch self {
            case .invalidEndpoint(let value): return "MCP Server 地址无效：\(value)"
            case .httpStatus(let code): return "MCP Server 返回 HTTP \(code)"
            case .rpcError(let message): return "MCP 返回错误：\(message)"
            case .emptyResult: return "MCP 工具未返回内容"
            }
        }
    }

    /// 调用 MCP Server 上的工具。
    /// - parameter endpoint: MCP Server 的 HTTP 地址。
    /// - parameter toolName: 远端工具名。
    /// - parameter arguments: 工具参数对象。
    /// - parameter headers: 自定义请求头（如 Authorization）。
    /// - parameter timeout: 超时秒数。
    /// - returns: 工具结果的文本（多个 content 块以换行拼接，结构化 JSON 原样回传）。
    static func callTool(
        endpoint: String,
        toolName: String,
        arguments: [String: Any],
        headers: [String: String],
        timeout: TimeInterval
    ) async throws -> String {
        guard let url = URL(string: endpoint.trimmingCharacters(in: .whitespaces)),
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            throw MCPError.invalidEndpoint(endpoint)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("2024-11-05", forHTTPHeaderField: "MCP-Protocol-Version")
        request.timeoutInterval = min(max(timeout, 1), 120)
        for (key, value) in headers where !key.isEmpty {
            // 保留字段由我们控制，避免被覆盖导致协议错误。
            let lower = key.lowercased()
            guard !["content-type", "accept", "mcp-protocol-version"].contains(lower) else { continue }
            request.setValue(value, forHTTPHeaderField: key)
        }

        let payload: [String: Any] = [
            "jsonrpc": "2.0",
            "id": Int(Date().timeIntervalSince1970 * 1000),
            "method": "tools/call",
            "params": [
                "name": toolName,
                "arguments": arguments
            ] as [String: Any]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw MCPError.httpStatus(http.statusCode)
        }

        // Streamable HTTP 可能返回 SSE（text/event-stream）；取第一条 data 帧的 JSON。
        let jsonData = extractJSONData(from: data, response: response)
        guard let jsonData else { throw MCPError.emptyResult }

        guard let object = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            throw MCPError.emptyResult
        }
        if let error = object["error"] as? [String: Any] {
            let message = error["message"] as? String ?? "未知错误"
            throw MCPError.rpcError(message)
        }
        guard let result = object["result"] as? [String: Any] else {
            throw MCPError.emptyResult
        }

        // MCP 工具结果：result.content 为数组，元素含 type=text 与 text；结构化内容 JSON 原样回传。
        if let contents = result["content"] as? [[String: Any]] {
            let texts = contents.compactMap { item -> String? in
                guard let type = item["type"] as? String else { return nil }
                if type == "text" { return item["text"] as? String }
                // 图片/资源等：回传类型与可见描述，便于模型理解。
                if let mimetype = item["mimeType"] as? String {
                    return "[MCP 资源 \(mimetype)]"
                }
                return nil
            }
            let joined = texts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty { return String(joined.prefix(16_000)) }
        }
        if let structured = result["structuredContent"] {
            return String((try? JSONSerialization.data(withJSONObject: structured)).flatMap {
                String(data: $0, encoding: .utf8)
            }?.prefix(16_000) ?? "")
        }
        throw MCPError.emptyResult
    }

    /// 从响应体提取 JSON：普通响应直接用；SSE 响应取首条 data 帧。
    private static func extractJSONData(from data: Data, response: URLResponse) -> Data? {
        if let http = response as? HTTPURLResponse,
           let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased(),
           contentType.contains("text/event-stream") {
            let text = String(data: data, encoding: .utf8) ?? ""
            for line in text.split(separator: "\n") where line.hasPrefix("data:") {
                let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                if !payload.isEmpty, payload != "[DONE]", let d = payload.data(using: .utf8) {
                    return d
                }
            }
            return nil
        }
        return data
    }
}
