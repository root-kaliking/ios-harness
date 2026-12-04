//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation

/// 一条 SSE 事件。字段遵循 Server-Sent Events 规范。
struct SSEEvent: Sendable {
    var event: String?
    var data: String
    var id: String?
}

/// 原生 SSE 解析器：把 URLSession.AsyncBytes 的行流解析成 SSEEvent 异步序列。
/// 规则：空行表示一个事件结束；以 ":" 开头的是注释/心跳，忽略；
/// "field: value" 中 field 支持 event / data / id / retry。
/// 零第三方依赖。
enum SSEParser {
    static func events(from bytes: URLSession.AsyncBytes) -> AsyncThrowingStream<SSEEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                var eventName: String?
                var dataLines: [String] = []
                var eventID: String?

                func flush() {
                    guard !dataLines.isEmpty else { return }
                    let event = SSEEvent(
                        event: eventName,
                        data: dataLines.joined(separator: "\n"),
                        id: eventID
                    )
                    continuation.yield(event)
                    eventName = nil
                    dataLines.removeAll()
                    // id 按规范跨事件保留，这里在每次 flush 后保留 eventID
                }

                do {
                    for try await rawLine in bytes.lines {
                        try Task.checkCancellation()

                        // AsyncBytes.lines 以 \n 分行，CRLF 场景下行尾会残留 \r。
                        // 若不剥离，空行 "\r" 不会被 isEmpty 识别，连续 data 行就
                        // 会被合并进同一个事件。
                        let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine

                        if line.isEmpty {
                            flush()
                            continue
                        }
                        if line.hasPrefix(":") {
                            // 注释行（常见于心跳保活）
                            continue
                        }

                        let (field, value) = parseLine(line)
                        switch field {
                        case "event":
                            eventName = value
                        case "data":
                            // LLM 流式 API 的每个 data 行都是一条独立的 JSON chunk。
                            // 部分网关不发送空行分隔，若按 SSE 规范把连续 data 行
                            // 合并（用 \n 连接），JSONDecoder 会拿到拼接后的非合法
                            // JSON 而解码失败。这里逐行立即产出，保证一行一事件。
                            dataLines.append(value)
                            flush()
                        case "id":
                            eventID = value
                        case "retry":
                            break
                        default:
                            break
                        }
                    }
                    flush() // 流末尾没有空行时补发最后一条
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: APIError.cancelled)
                } catch {
                    continuation.finish(throwing: error)
                }
            }

            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// 解析 "field: value"，去掉冒号后最多一个空格（SSE 规范）。
    private static func parseLine(_ line: String) -> (field: String, value: String) {
        guard let colon = line.firstIndex(of: ":") else {
            return (line, "")
        }
        let field = String(line[..<colon])
        var value = String(line[line.index(after: colon)...])
        if value.hasPrefix(" ") {
            value.removeFirst()
        }
        return (field, value)
    }
}
