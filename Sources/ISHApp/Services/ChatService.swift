//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation

/// 流式输出的单个片段：文本增量、流结束时的一组工具调用请求，或用量统计。
enum StreamChunk {
    case text(String)
    case toolCalls([ToolCall])
    case usage(TokenUsage)
}

/// 对话网络服务。用原生 URLSession bytes + SSEParser 实现流式输出，零第三方依赖。
/// 连接超时与读取超时分开配置，请求头由预设的自定义头提供，密钥从 Keychain 读取。
/// 持有当前请求任务，便于「停止生成」时真正中断网络流。
/// 隔离到 MainActor，避免 activeTask 在取消/完成两条路径上产生数据竞争。
@MainActor
final class ChatService {
    private var activeTask: Task<Void, Never>?

    /// 中断当前流。供停止生成、发送新消息、页面退出时调用。
    func cancel() {
        activeTask?.cancel()
        activeTask = nil
    }

    /// 发起流式请求，逐段吐出 StreamChunk。整个序列的生命周期由调用方的 Task 控制。
    func stream(
        preset: ModelPreset,
        messages: [ChatMessage],
        systemPrompt: String,
        apiKey: String,
        tools: [ToolDefinition]
    ) -> AsyncThrowingStream<StreamChunk, Error> {
        AsyncThrowingStream { continuation in
            let task = Task { [weak self] in
                let startedAt = Date()
                var debugID: UUID?
                var statusCode: Int?
                // 统一收尾：无论成功/失败/取消都落一条调试记录，避免遗漏。
                // DebugLogService 为 @MainActor，局部函数需同样隔离才能在同步上下文调用。
                @MainActor func markFinished(_ outcome: DebugOutcome, error: String? = nil) {
                    guard let id = debugID else { return }
                    DebugLogService.shared.finish(
                        id: id,
                        statusCode: statusCode,
                        duration: Date().timeIntervalSince(startedAt),
                        outcome: outcome,
                        errorMessage: error
                    )
                }

                do {
                    let provider = LLMProviderFactory.provider(for: preset.apiProtocol)
                    let request = try provider.makeRequest(
                        preset: preset,
                        messages: messages,
                        systemPrompt: systemPrompt,
                        apiKey: apiKey,
                        tools: tools
                    )
                    debugID = DebugLogService.shared.begin(
                        presetName: preset.name,
                        modelName: preset.modelName,
                        endpoint: preset.baseURL,
                        request: request
                    )

                    // 连接/读取超时分开：timeoutIntervalForRequest 管连接与每次数据到达间隔，
                    // timeoutIntervalForResource 管整体时长上限。
                    let config = URLSessionConfiguration.default
                    config.timeoutIntervalForRequest = preset.connectTimeout
                    config.timeoutIntervalForResource = max(preset.readTimeout, preset.connectTimeout)
                    let session = URLSession(configuration: config)
                    defer { session.invalidateAndCancel() }

                    let (bytes, response) = try await session.bytes(for: request)
                    try Task.checkCancellation()

                    if let http = response as? HTTPURLResponse {
                        statusCode = http.statusCode
                        if !(200..<300).contains(http.statusCode) {
                            var errorBody = ""
                            for try await line in bytes.lines.prefix(8) {
                                errorBody += line
                                if errorBody.count > 512 { break }
                            }
                            throw APIError.httpStatus(http.statusCode, message: errorBody)
                        }
                        // 若地址只填到 base URL（如 .../v1），部分网关会返回网站首页 HTML（HTTP 200）。
                        // 不拦截的话 SSE 解析得到 0 事件、静默正常结束，用户看到的就是「无回复」。
                        let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
                        if contentType.contains("text/html") || contentType.contains("application/json") {
                            throw APIError.unexpectedResponse(
                                "收到网页或普通 JSON 而非流式数据（Content-Type: \(contentType)）。请检查 API 地址是否填到完整 endpoint，例如 .../v1/chat/completions。"
                            )
                        }
                    }

                    var collector = ToolCallCollector()
                    var usageCollector = UsageCollector()
                    var eventCount = 0
                    for try await event in SSEParser.events(from: bytes) {
                        try Task.checkCancellation()
                        eventCount += 1
                        if let id = debugID {
                            let raw = "event: \(event.event ?? "message")\ndata: \(event.data)"
                            DebugLogService.shared.appendEvent(raw, to: id)
                        }
                        if provider.isTerminal(event) {
                            // Anthropic 的 message_delta 携带 output_tokens，可能先于 message_stop 到达；
                            // 部分服务在终态帧里才带 usage，故终态帧也尝试解析一次。
                            if let usage = try? provider.usageDelta(from: event) {
                                usageCollector.collect(usage)
                            }
                            break
                        }
                        // 单个畸形帧不应毁掉整条回复：解析失败只记日志并跳过该帧。
                        // 部分网关会混入非标准增量（如 reasoning_content、异常 tool_calls 分片），
                        // 严格解码会让整个请求抛错，表现为「请求失败」而非部分内容。
                        do {
                            if let delta = try provider.textDelta(from: event), !delta.isEmpty {
                                continuation.yield(.text(delta))
                            }
                        } catch {
                            Self.logMalformedFrame(event, error: error, kind: "文本")
                        }
                        do {
                            collector.collect(try provider.toolCallDeltas(from: event))
                        } catch {
                            Self.logMalformedFrame(event, error: error, kind: "工具调用")
                        }
                        if let usage = try? provider.usageDelta(from: event) {
                            usageCollector.collect(usage)
                        }
                    }

                    // 一个 SSE 事件都没解析到却正常结束，属于异常：给出明确诊断，
                    // 避免用户只看到空气泡而没有任何反馈。
                    if eventCount == 0 {
                        throw APIError.unexpectedResponse(
                            "流式响应中没有解析到任何数据事件。请确认 API 地址填到完整 endpoint（例如 .../v1/chat/completions），且服务端支持 SSE 流式输出。"
                        )
                    }

                    // 工具调用与用量在流结束时一次性交付给上层。
                    let calls = collector.finish()
                    if !calls.isEmpty {
                        continuation.yield(.toolCalls(calls))
                    }
                    if !usageCollector.isEmpty {
                        continuation.yield(.usage(usageCollector.total))
                    }
                    markFinished(.success)
                    continuation.finish()
                } catch is CancellationError {
                    markFinished(.cancelled)
                    continuation.finish(throwing: APIError.cancelled)
                } catch let error as APIError {
                    markFinished(.failed, error: error.localizedDescription)
                    continuation.finish(throwing: error)
                } catch {
                    markFinished(.failed, error: error.localizedDescription)
                    continuation.finish(throwing: error)
                }
                self?.activeTask = nil
            }
            self.activeTask = task
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// 记录无法解析的 SSE 帧原文（截断），便于定位网关的非标准增量格式。
    private static func logMalformedFrame(_ event: SSEEvent, error: Error, kind: String) {
        let preview = String(event.data.prefix(400))
        LogService.shared.warning(
            "跳过无法解析的\(kind)增量帧：\(error.localizedDescription)；原文：\(preview)",
            subsystem: "Chat"
        )
    }

    deinit {
        activeTask?.cancel()
    }
}
