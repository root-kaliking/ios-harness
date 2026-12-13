//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation

/// 工具执行来源。local 由 App 内置执行器处理，remote 通过 HTTP 调度外部主机，
/// script 在 JSCore 沙盒执行，mcp 由 P4 的 MCP 客户端调用外部 MCP Server，
/// linux 在 ISH Linux 用户态沙箱（WASI + 真实编译的 coreutils）中执行。
enum ToolSource: String, Codable, CaseIterable, Identifiable, Sendable {
    case local
    case remote
    case script
    case mcp
    case wasm
    case linux

    var id: String { rawValue }

    var title: String {
        switch self {
        case .local: return "本地工具"
        case .remote: return "远程调度"
        case .script: return "脚本"
        case .mcp: return "MCP 工具"
        case .wasm: return "WASM 模块"
        case .linux: return "Linux 命令"
        }
    }
}

/// HTTP 方法。远程工具使用。
enum ToolHTTPMethod: String, Codable, CaseIterable, Identifiable, Sendable {
    case post
    case get
    case put

    var id: String { rawValue }

    var title: String { rawValue.uppercased() }
}

/// 工具定义（对应 function calling 的 function 描述）。
/// remote 来源时，endpoint/method/headers/timeout 决定如何向外部主机发起请求。
struct ToolDefinition: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var name: String
    var toolDescription: String
    var source: ToolSource
    /// JSON Schema 字符串，描述入参。
    var parametersSchema: String
    var isEnabled: Bool

    // MARK: - 远程调度配置（仅 source == .remote 时生效）

    /// 远程 HTTP 地址（含 scheme）。
    var remoteEndpoint: String
    var remoteMethod: ToolHTTPMethod
    /// 远程请求的自定义请求头。
    var remoteHeaders: [String: String]
    /// 单次远程调用超时（秒）。
    var remoteTimeout: TimeInterval

    // MARK: - 脚本工具配置（仅 source == .script 时生效）
    /// JavaScript 源码，约定定义全局函数 run(args)，args 为参数对象，返回值转成字符串回填。
    var scriptCode: String
    /// 脚本执行超时（秒），防止死循环占用线程。
    var scriptTimeout: TimeInterval

    // MARK: - MCP 工具配置（仅 source == .mcp 时生效）
    /// MCP Server 上实际的工具名（本地 name 可与之不同，避免与其他插件冲突）。
    var mcpToolName: String

    // MARK: - WASM 工具配置（仅 source == .wasm 时生效）
    /// WASM 模块的 base64 编码字节。清单里内联，导入时解码执行。
    var wasmBase64: String
    /// 调用的导出函数名（默认 run）。
    var wasmExportName: String

    init(
        id: UUID = UUID(),
        name: String = "",
        toolDescription: String = "",
        source: ToolSource = .local,
        parametersSchema: String = "{}",
        isEnabled: Bool = true,
        remoteEndpoint: String = "",
        remoteMethod: ToolHTTPMethod = .post,
        remoteHeaders: [String: String] = [:],
        remoteTimeout: TimeInterval = 30,
        scriptCode: String = "",
        scriptTimeout: TimeInterval = 5,
        mcpToolName: String = "",
        wasmBase64: String = "",
        wasmExportName: String = "run"
    ) {
        self.id = id
        self.name = name
        self.toolDescription = toolDescription
        self.source = source
        self.parametersSchema = parametersSchema
        self.isEnabled = isEnabled
        self.remoteEndpoint = remoteEndpoint
        self.remoteMethod = remoteMethod
        self.remoteHeaders = remoteHeaders
        self.remoteTimeout = remoteTimeout
        self.scriptCode = scriptCode
        self.scriptTimeout = scriptTimeout
        self.mcpToolName = mcpToolName
        self.wasmBase64 = wasmBase64
        self.wasmExportName = wasmExportName
    }

    /// 自定义解码：远程调度字段为后加字段，旧版本 data 缺失时用默认值填充，
    /// 保证 iOS 16 JSON fallback 下升级 App 后老工具配置仍可读。
    enum CodingKeys: String, CodingKey {
        case id, name, toolDescription, source, parametersSchema, isEnabled
        case remoteEndpoint, remoteMethod, remoteHeaders, remoteTimeout
        case scriptCode, scriptTimeout, mcpToolName, wasmBase64, wasmExportName
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        toolDescription = try c.decode(String.self, forKey: .toolDescription)
        source = try c.decode(ToolSource.self, forKey: .source)
        parametersSchema = try c.decode(String.self, forKey: .parametersSchema)
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        remoteEndpoint = try c.decodeIfPresent(String.self, forKey: .remoteEndpoint) ?? ""
        remoteMethod = try c.decodeIfPresent(ToolHTTPMethod.self, forKey: .remoteMethod) ?? .post
        remoteHeaders = try c.decodeIfPresent([String: String].self, forKey: .remoteHeaders) ?? [:]
        remoteTimeout = try c.decodeIfPresent(TimeInterval.self, forKey: .remoteTimeout) ?? 30
        scriptCode = try c.decodeIfPresent(String.self, forKey: .scriptCode) ?? ""
        scriptTimeout = try c.decodeIfPresent(TimeInterval.self, forKey: .scriptTimeout) ?? 5
        mcpToolName = try c.decodeIfPresent(String.self, forKey: .mcpToolName) ?? ""
        wasmBase64 = try c.decodeIfPresent(String.self, forKey: .wasmBase64) ?? ""
        wasmExportName = try c.decodeIfPresent(String.self, forKey: .wasmExportName) ?? "run"
    }
}
