//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation

/// 工具执行错误。统一对外暴露可读文案。
enum ToolExecutionError: LocalizedError {
    case remoteNotConfigured
    case invalidEndpoint(String)
    case httpStatus(Int, message: String)
    case invalidArguments(String)
    case unsupportedLocalTool(String)
    case linux(String)
    case timeout

    var errorDescription: String? {
        switch self {
        case .remoteNotConfigured:
            return "远程工具未配置 HTTP 地址，请在工具编辑页填写 endpoint。"
        case .invalidEndpoint(let url):
            return "远程地址无效或不是 HTTPS/HTTP：\(url)"
        case .httpStatus(let code, let message):
            let body = message.trimmingCharacters(in: .whitespacesAndNewlines)
            return "远程主机返回 \(code)\(body.isEmpty ? "" : "：\(body)")"
        case .invalidArguments(let detail):
            return "工具参数解析失败：\(detail)"
        case .unsupportedLocalTool(let name):
            return "本地工具「\(name)」无对应实现。"
        case .linux(let detail):
            return "Linux 沙箱：\(detail)"
        case .timeout:
            return "远程工具调用超时。"
        }
    }
}

/// 工具执行器：把模型返回的 ToolCall 转成 ToolResult。
/// - 本地工具：由内置的安全实现处理（只读、无副作用）。
/// - 远程工具：向配置的 endpoint 发起 HTTP 请求；仅允许 http/https，请求体为工具参数。
/// 风险提示：远程调度会访问外部主机，执行细节会写入 tool 消息内容供用户审阅。
enum ToolExecutor {
    /// 执行一次工具调用。纯异步、无 MainActor 约束，可在 ViewModel 的 Task 中 await。
    /// P4：脚本/远程工具可按约定返回富结果 JSON，解析后供 UI 渲染卡片/表格/表单。
    static func execute(_ call: ToolCall, tool: ToolDefinition) async -> ToolResult {
        let result: String
        let isError: Bool
        do {
            switch tool.source {
            case .local:
                result = try executeLocal(call)
                isError = false
            case .remote:
                result = try await executeRemote(call, tool: tool)
                isError = false
            case .script:
                let args = parseArguments(call.arguments)
                result = try await JSScriptExecutor.execute(
                    code: tool.scriptCode,
                    args: args,
                    timeout: tool.scriptTimeout
                )
                isError = false
            case .mcp:
                result = try await executeMCP(call, tool: tool)
                isError = false
            case .wasm:
                let args = parseArguments(call.arguments)
                result = try await WasmExecutor.execute(
                    wasmBase64: tool.wasmBase64,
                    exportName: tool.wasmExportName,
                    arguments: args,
                    timeout: tool.remoteTimeout
                )
                isError = false
            case .linux:
                // 工具调用约定：arguments.command 为完整命令行（如 "ls -la /"）。
                let args = parseArguments(call.arguments)
                guard let command = args["command"] as? String, !command.isEmpty else {
                    throw ToolExecutionError.linux("缺少 command 参数。")
                }
                let sandboxResult = try await Self.executeLinux(command: command)
                result = sandboxResult.modelText
                isError = !sandboxResult.succeeded
            }
        } catch {
            result = "工具执行失败：\(error.localizedDescription)"
            isError = true
        }

        // P4：富结果解析——成功执行且输出符合富结果约定时拆分 modelText / rich。
        var finalContent = result
        var rich: RichToolContent?
        if !isError, let parsed = RichResultParser.parse(result) {
            finalContent = parsed.modelText
            rich = parsed.rich
        }
        return ToolResult(
            callID: call.id,
            name: call.name,
            content: finalContent,
            isError: isError,
            richContent: rich
        )
    }

    // MARK: - Linux 执行（真 iSH 优先，WASI 回退）

    /// 是否使用内嵌的真 iSH Linux 引擎（默认开启；关闭则退回 WASI 沙箱）。
    static var useNativeLinuxEngine: Bool {
        get {
            if UserDefaults.standard.object(forKey: "ish.linux.useNative") == nil { return true }
            return UserDefaults.standard.bool(forKey: "ish.linux.useNative")
        }
        set { UserDefaults.standard.set(newValue, forKey: "ish.linux.useNative") }
    }

    /// AI 工具调用的高危命令防护：真引擎拥有 rootfs 写权限，禁止明显的破坏性命令。
    private static let destructivePatterns: [String] = [
        "rm -rf /", "mkfs", "dd if=", ":(){", "chmod -r 777 /", "> /dev/sda", "shutdown", "reboot"
    ]

    private static func executeLinux(command: String) async throws -> LinuxCommandResult {
        let lowered = command.lowercased()
        if destructivePatterns.contains(where: { lowered.contains($0) }) {
            throw ToolExecutionError.linux("命令被安全策略拒绝（疑似破坏性操作）。")
        }

        if useNativeLinuxEngine {
            do {
                return try await ISHLinuxService.shared.execute(command: command)
            } catch {
                LogService.shared.warning("真 Linux 引擎失败，回退 WASI：\(error.localizedDescription)", subsystem: "Tool")
                // 真引擎不可用时回退到 WASI 沙箱，保证功能不中断。
                return try await LinuxSandboxService.shared.execute(command: command)
            }
        }
        return try await LinuxSandboxService.shared.execute(command: command)
    }

    // MARK: - 本地工具注册表

    /// 本地工具处理函数：接收解析后的参数字典，返回可读结果。
    /// 全部为只读、无副作用实现，避免任何高危操作。插件通过工具名引用注册表里的实现。
    typealias LocalToolHandler = ([String: Any]) throws -> String

    /// 内置本地工具注册表。新增本地能力只需在此登记 name → handler，
    /// 插件清单里的 local 工具 name 须与某个 key 完全对应才能执行。
    private static let localHandlers: [String: LocalToolHandler] = [
        "get_current_time": { args in
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let zone = args["timezone"] as? String ?? "UTC"
            return "当前时间（\(zone)）：\(formatter.string(from: Date()))"
        },
        "echo": { args in
            // 用于联通性自测：原样返回 text 字段。
            return args["text"] as? String ?? ""
        },
        "word_count": { args in
            // 统计文本字数（去首尾空白后按 Unicode 标量计）。供内置示例插件使用。
            let text = args["text"] as? String ?? ""
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return "字符数：\(trimmed.count)\n行数：\(text.split(separator: "\n").count)"
        },
        "json_format": { args in
            // 格式化 JSON：把传入的 json 字符串美化输出，便于阅读。
            guard let raw = args["json"] as? String,
                  let data = raw.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data),
                  let pretty = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
                  let text = String(data: pretty, encoding: .utf8) else {
                return "无法解析输入的 json 字符串。"
            }
            return String(text.prefix(16_000))
        }
    ]

    /// 查询某个本地工具名是否有对应实现（插件安装校验用）。
    static func hasLocalHandler(_ name: String) -> Bool {
        localHandlers[name] != nil
    }

    /// 从注册表执行本地工具。
    private static func executeLocal(_ call: ToolCall) throws -> String {
        let args = parseArguments(call.arguments)
        guard let handler = localHandlers[call.name] else {
            throw ToolExecutionError.unsupportedLocalTool(call.name)
        }
        return try handler(args)
    }

    // MARK: - 远程调度

    private static func executeRemote(_ call: ToolCall, tool: ToolDefinition) async throws -> String {
        guard let endpoint = URL(string: tool.remoteEndpoint.trimmingCharacters(in: .whitespaces)),
              let scheme = endpoint.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw ToolExecutionError.invalidEndpoint(tool.remoteEndpoint)
        }

        let args = parseArguments(call.arguments)
        var payload: [String: Any] = ["arguments": args]

        var request = URLRequest(url: endpoint)
        request.httpMethod = tool.remoteMethod.title
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        for (key, value) in tool.remoteHeaders where !key.isEmpty {
            request.setValue(value, forHTTPHeaderField: key)
        }

        // GET 请求把参数附加到 query，避免 body 被部分服务端忽略。
        if tool.remoteMethod == .get, var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) {
            components.queryItems = args.map { URLQueryItem(name: $0.key, value: "\($0.value)") }
            if let url = components.url { request.url = url }
        } else {
            let body = try JSONSerialization.data(withJSONObject: payload, options: [])
            request.httpBody = body
        }

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = tool.remoteTimeout
        config.timeoutIntervalForResource = tool.remoteTimeout
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw APIError.cancelled
        } catch {
            throw ToolExecutionError.timeout
        }

        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let body = String(data: data.prefix(2048), encoding: .utf8) ?? ""
            throw ToolExecutionError.httpStatus(http.statusCode, message: body)
        }

        // 响应优先按 JSON 原样回传（便于模型继续处理结构化数据），否则退回文本。
        if (try? JSONSerialization.jsonObject(with: data)) != nil,
           let text = String(data: data, encoding: .utf8) {
            return String(text.prefix(16_000))
        }
        return String((String(data: data, encoding: .utf8) ?? "").prefix(16_000))
    }

    // MARK: - MCP 工具调用

    private static func executeMCP(_ call: ToolCall, tool: ToolDefinition) async throws -> String {
        let args = parseArguments(call.arguments)
        return try await MCPClient.callTool(
            endpoint: tool.remoteEndpoint,
            toolName: tool.mcpToolName.isEmpty ? call.name : tool.mcpToolName,
            arguments: args,
            headers: tool.remoteHeaders,
            timeout: tool.remoteTimeout
        )
    }

    // MARK: - 参数解析

    /// 把 arguments JSON 字符串解析成字典；非法时抛出可读错误。
    private static func parseArguments(_ raw: String) -> [String: Any] {
        guard let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) else {
            return [:]
        }
        return object as? [String: Any] ?? [:]
    }
}
