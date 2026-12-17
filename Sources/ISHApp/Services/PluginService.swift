//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation

/// 插件相关错误。统一对外暴露可读文案。
enum PluginError: LocalizedError {
    case invalidJSON(String)
    case missingField(String)
    case duplicateTool(String)
    case unsupportedLocalTool(String)
    case invalidEndpoint(String)
    case invalidSchema(String)
    case tooLarge
    case versionTooNew(String)
    case scriptTooLarge(String)
    case invalidScriptTimeout(String)
    case duplicatePermission(String)
    case invalidTrigger(String)
    case duplicateTrigger(String)
    case invalidDomain(String)
    case invalidHook(String)

    var errorDescription: String? {
        switch self {
        case .invalidJSON(let detail):
            return "插件清单不是合法 JSON：\(detail)"
        case .missingField(let field):
            return "插件清单缺少必填字段：\(field)"
        case .duplicateTool(let name):
            return "插件内工具名重复：\(name)"
        case .unsupportedLocalTool(let name):
            return "插件引用的本地工具「\(name)」无内置实现（可用：get_current_time、echo、word_count、json_format）。"
        case .invalidEndpoint(let value):
            return "插件远程地址无效或不是 http/https：\(value)"
        case .invalidSchema(let name):
            return "工具「\(name)」的入参 JSON Schema 不是合法 JSON 对象。"
        case .tooLarge:
            return "插件清单过大（上限 512 KB），请精简后重试。"
        case .versionTooNew(let version):
            return "插件版本 \(version) 高于当前支持的清单版本 1。"
        case .scriptTooLarge(let name):
            return "脚本「\(name)」的代码过大（上限 64 KB）。"
        case .invalidScriptTimeout(let name):
            return "脚本「\(name)」的超时须在 1–60 秒之间。"
        case .duplicatePermission(let value):
            return "插件重复声明权限：\(value)"
        case .invalidTrigger(let value):
            return "上下文提供者触发词「\(value)」无效（限 1–24 位字母、数字、下划线）。"
        case .duplicateTrigger(let value):
            return "上下文提供者触发词重复：\(value)"
        case .invalidDomain(let value):
            return "网络白名单域名「\(value)」无效：只支持 host，不含协议与路径。"
        case .invalidHook(let detail):
            return "事件钩子配置无效：\(detail)"
        }
    }
}

/// 插件服务：清单解析、校验、导入导出与能力合并。
/// P0 采用「不物化」策略——插件贡献在读取时动态合并进 AppState，
/// 卸载插件零副作用，不污染用户手动配置的工具/模板。
enum PluginService {

    /// 清单格式标识与版本，便于后续兼容升级。
    static let format = "ish-plugin"
    static let schemaVersion = 1
    /// 清单文件大小上限，防止超大 JSON 撑爆内存。
    private static let maxManifestBytes = 512 * 1024
    /// 单个脚本工具源码上限（64 KB）。
    static let maxScriptBytes = 64 * 1024

    // MARK: - 解析与校验

    /// 从 JSON Data 解析并校验清单。
    static func parse(_ data: Data) throws -> PluginManifest {
        guard data.count <= maxManifestBytes else { throw PluginError.tooLarge }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest: PluginManifest
        do {
            manifest = try decoder.decode(PluginManifest.self, from: data)
        } catch {
            throw PluginError.invalidJSON(error.localizedDescription)
        }
        try validate(manifest)
        return manifest
    }

    /// 从 JSON 字符串解析。
    static func parse(_ json: String) throws -> PluginManifest {
        guard let data = json.data(using: .utf8) else {
            throw PluginError.invalidJSON("字符串无法编码为 UTF-8")
        }
        return try parse(data)
    }

    /// 校验清单合法性：必填字段、工具名唯一、本地工具可实现、远程地址合法、schema 合法。
    static func validate(_ manifest: PluginManifest) throws {
        let id = manifest.id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { throw PluginError.missingField("id") }
        guard !manifest.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw PluginError.missingField("name")
        }

        var seenNames = Set<String>()
        for tool in manifest.tools {
            let name = tool.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { throw PluginError.missingField("tools[].name") }
            guard !seenNames.contains(name) else { throw PluginError.duplicateTool(name) }
            seenNames.insert(name)

            // 入参 schema 必须是合法 JSON 对象（允许的占位 "{}"）。
            guard let schemaData = tool.parametersSchema.data(using: .utf8),
                  let schemaObject = try? JSONSerialization.jsonObject(with: schemaData),
                  schemaObject is [String: Any] else {
                throw PluginError.invalidSchema(name)
            }

            switch tool.source {
            case .local:
                guard ToolExecutor.hasLocalHandler(name) else {
                    throw PluginError.unsupportedLocalTool(name)
                }
            case .remote:
                let endpoint = tool.remoteEndpoint.trimmingCharacters(in: .whitespaces).lowercased()
                guard endpoint.hasPrefix("http://") || endpoint.hasPrefix("https://") else {
                    throw PluginError.invalidEndpoint(tool.remoteEndpoint)
                }
            case .script:
                guard !tool.scriptCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw PluginError.missingField("tools[].scriptCode")
                }
                guard tool.scriptCode.utf8.count <= PluginService.maxScriptBytes else {
                    throw PluginError.scriptTooLarge(name)
                }
                guard tool.scriptTimeout >= 1, tool.scriptTimeout <= 60 else {
                    throw PluginError.invalidScriptTimeout(name)
                }
            case .mcp:
                let endpoint = tool.remoteEndpoint.trimmingCharacters(in: .whitespaces).lowercased()
                guard endpoint.hasPrefix("http://") || endpoint.hasPrefix("https://") else {
                    throw PluginError.invalidEndpoint(tool.remoteEndpoint)
                }
                guard !tool.mcpToolName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw PluginError.missingField("tools[].mcpToolName")
                }
            case .wasm:
                guard !tool.wasmBase64.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      let data = Data(base64Encoded: tool.wasmBase64), !data.isEmpty else {
                    throw PluginError.invalidJSON("WASM 工具「\(name)」的 wasmBase64 不是合法 base64")
                }
                guard data.count <= 8 * 1024 * 1024 else {
                    throw PluginError.invalidJSON("WASM 工具「\(name)」模块超过 8 MB 上限")
                }
                guard !tool.wasmExportName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw PluginError.missingField("tools[].wasmExportName")
                }
            case .linux:
                // Linux 工具的命令白名单在运行时校验；安装期只需确认沙箱启用。
                // 无需额外字段，内置 wasm 随 App 分发。
                break
            }
        }

        for command in manifest.commands where command.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw PluginError.missingField("commands[].title")
        }

        // P3：权限声明去重。
        var seenPermissions = Set<PluginPermission>()
        for permission in manifest.permissions {
            guard seenPermissions.insert(permission).inserted else {
                throw PluginError.duplicatePermission(permission.rawValue)
            }
        }

        // P3：网络白名单域名需为合法 host（不含 scheme / 路径 / 通配）。
        for domain in manifest.networkDomains {
            let trimmed = domain.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  !trimmed.contains("/"),
                  !trimmed.contains(":"),
                  trimmed.contains("."),
                  URL(string: "https://\(trimmed)")?.host != nil else {
                throw PluginError.invalidDomain(domain)
            }
        }

        // P3：钩子校验——脚本非空且大小/超时合规，远程地址合法。
        for hook in manifest.hooks {
            switch hook.action.kind {
            case .script:
                guard !hook.action.scriptCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw PluginError.invalidHook("\(hook.event.rawValue) 的脚本代码为空")
                }
                guard hook.action.scriptCode.utf8.count <= PluginService.maxScriptBytes else {
                    throw PluginError.invalidHook("\(hook.event.rawValue) 的脚本超过 64 KB")
                }
                guard hook.action.timeout >= 1, hook.action.timeout <= 60 else {
                    throw PluginError.invalidHook("\(hook.event.rawValue) 的超时须为 1–60 秒")
                }
            case .remote:
                let endpoint = hook.action.remoteEndpoint.trimmingCharacters(in: .whitespaces).lowercased()
                guard endpoint.hasPrefix("http://") || endpoint.hasPrefix("https://") else {
                    throw PluginError.invalidEndpoint(hook.action.remoteEndpoint)
                }
            }
        }

        // P3：上下文提供者校验——触发词合法且唯一，后端配置完整。
        var seenTriggers = Set<String>()
        for provider in manifest.contextProviders {
            let trigger = provider.trigger.trimmingCharacters(in: .whitespacesAndNewlines)
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_"))
            guard !trigger.isEmpty, trigger.count <= 24,
                  trigger.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
                throw PluginError.invalidTrigger(provider.trigger)
            }
            guard seenTriggers.insert(trigger).inserted else {
                throw PluginError.duplicateTrigger(trigger)
            }
            switch provider.source {
            case .local:
                guard ["clipboard", "currentDate"].contains(provider.localKind) else {
                    throw PluginError.invalidHook("上下文提供者 \(trigger) 的 localKind 无效（可用 clipboard、currentDate）")
                }
            case .script:
                guard !provider.scriptCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw PluginError.invalidHook("上下文提供者 \(trigger) 的脚本代码为空")
                }
                guard provider.scriptCode.utf8.count <= PluginService.maxScriptBytes else {
                    throw PluginError.invalidHook("上下文提供者 \(trigger) 的脚本超过 64 KB")
                }
            case .remote:
                let endpoint = provider.remoteEndpoint.trimmingCharacters(in: .whitespaces).lowercased()
                guard endpoint.hasPrefix("http://") || endpoint.hasPrefix("https://") else {
                    throw PluginError.invalidEndpoint(provider.remoteEndpoint)
                }
            }
        }

        // P4：服务校验——名字唯一，后端配置完整。
        var seenServices = Set<String>()
        for service in manifest.services {
            let name = service.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { throw PluginError.missingField("services[].name") }
            guard seenServices.insert(name).inserted else {
                throw PluginError.invalidHook("服务名重复：\(name)")
            }
            switch service.source {
            case .local:
                guard ["echo", "uppercase"].contains(service.localKind) else {
                    throw PluginError.invalidHook("服务 \(name) 的 localKind 无效（可用 echo、uppercase）")
                }
            case .script:
                guard !service.scriptCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw PluginError.invalidHook("服务 \(name) 的脚本代码为空")
                }
                guard service.scriptCode.utf8.count <= PluginService.maxScriptBytes else {
                    throw PluginError.invalidHook("服务 \(name) 的脚本超过 64 KB")
                }
            case .remote:
                let endpoint = service.remoteEndpoint.trimmingCharacters(in: .whitespaces).lowercased()
                guard endpoint.hasPrefix("http://") || endpoint.hasPrefix("https://") else {
                    throw PluginError.invalidEndpoint(service.remoteEndpoint)
                }
            }
        }
    }

    // MARK: - 导出

    /// 把清单导出为美化 JSON，便于分享与备份。
    static func exportData(_ manifest: PluginManifest) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(manifest)
    }

    // MARK: - 能力合并（不物化）

    /// 合并工具：用户手动工具 + 所有启用插件贡献的工具，按 name 去重。
    /// 用户手动工具优先（先加入），插件同名工具不覆盖，避免用户配置被隐式改写。
    static func mergeTools(userTools: [ToolDefinition], plugins: [InstalledPlugin]) -> [ToolDefinition] {
        var result: [ToolDefinition] = []
        var names = Set<String>()
        for tool in userTools where tool.isEnabled {
            let key = tool.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, !names.contains(key) else { continue }
            names.insert(key)
            result.append(tool)
        }
        for plugin in plugins where plugin.isEnabled {
            for tool in plugin.manifest.tools where tool.isEnabled {
                // 脚本/WASM/Linux 工具必须用户显式授权后才暴露给模型，默认关闭。
                if (tool.source == .script || tool.source == .wasm || tool.source == .linux) && !plugin.scriptAuthorized { continue }
                let key = tool.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !key.isEmpty, !names.contains(key) else { continue }
                names.insert(key)
                result.append(tool)
            }
        }
        return result
    }

    /// 合并快捷指令：用户模板 + 启用插件贡献的模板，按 title 去重（用户优先）。
    static func mergeCommands(userTemplates: [PromptTemplate], plugins: [InstalledPlugin]) -> [PromptTemplate] {
        var result: [PromptTemplate] = []
        var titles = Set<String>()
        for template in userTemplates {
            let key = template.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, !titles.contains(key) else { continue }
            titles.insert(key)
            result.append(template)
        }
        for plugin in plugins where plugin.isEnabled {
            for template in plugin.manifest.commands {
                let key = template.title.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !key.isEmpty, !titles.contains(key) else { continue }
                titles.insert(key)
                result.append(template)
            }
        }
        return result
    }

    /// 合并系统提示词片段：用户基础提示词 + 启用插件的片段（按安装顺序换行拼接）。
    static func composeSystemPrompt(base: String, plugins: [InstalledPlugin]) -> String {
        let snippets = plugins
            .filter { $0.isEnabled }
            .compactMap { $0.manifest.promptSnippet }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !snippets.isEmpty else { return base }
        let baseTrimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
        let addition = snippets.joined(separator: "\n")
        return baseTrimmed.isEmpty ? addition : "\(baseTrimmed)\n\n\(addition)"
    }

    // MARK: - 内置插件

    /// 随 App 附带的内置示例插件：贡献两个本地工具与一个快捷指令，默认启用、不可卸载（可禁用）。
    static let builtInManifests: [PluginManifest] = [
        PluginManifest(
            id: "com.kaliking.ish.builtin.utilities",
            name: "实用工具集",
            version: "1.0",
            author: "ISH",
            pluginDescription: "内置示例插件：提供字数统计、JSON 格式化两个本地工具、一个代码审查快捷指令，以及 @clipboard 上下文提供者。所有能力在设备本地运行，不访问网络。",
            capabilities: [.localTool, .command, .contextProvider],
            tools: [
                ToolDefinition(
                    name: "word_count",
                    toolDescription: "统计给定文本的字符数与行数。参数 text 为待统计文本。",
                    source: .local,
                    parametersSchema: "{\"type\":\"object\",\"properties\":{\"text\":{\"type\":\"string\",\"description\":\"待统计文本\"}},\"required\":[\"text\"]}"
                ),
                ToolDefinition(
                    name: "json_format",
                    toolDescription: "格式化 JSON 字符串为易读形式。参数 json 为 JSON 文本。",
                    source: .local,
                    parametersSchema: "{\"type\":\"object\",\"properties\":{\"json\":{\"type\":\"string\",\"description\":\"JSON 文本\"}},\"required\":[\"json\"]}"
                )
            ],
            commands: [
                PromptTemplate(title: "审查并优化", content: "请审查以下代码，指出潜在问题并给出改进版本：\n", isBuiltIn: true)
            ],
            promptSnippet: nil,
            permissions: [],
            networkDomains: [],
            hooks: [],
            contextProviders: [
                ContextProviderDefinition(
                    trigger: "clipboard",
                    title: "剪贴板内容",
                    providerDescription: "把当前剪贴板文本插入到对话中",
                    source: .local,
                    localKind: "clipboard"
                )
            ]
        ),
        // ISH Linux 用户态沙箱：提供真实编译的 coreutils（wasm32-wasip1）。
        // 默认禁用脚本授权，用户须在插件页点「授权脚本/Linux」后才暴露给模型。
        PluginManifest(
            id: "com.kaliking.ish.builtin.linux",
            name: "ISH Linux 沙箱",
            version: "1.0",
            author: "ISH",
            pluginDescription: "在 App 沙箱内运行内嵌 iSH ARM64 内核（Alpine Linux，GPLv3）。这是真 Linux：可 apk add 安装 python3/nodejs/npm 等任意软件包，支持多进程、管道与文件持久化。若真引擎不可用会自动退回轻量 WASI 沙箱。默认未授权，请在插件页开启。",
            capabilities: [.linuxTool],
            tools: [
                ToolDefinition(
                    name: "linux_exec",
                    toolDescription: "在真 Linux（Alpine，iSH 内核）中执行一条 shell 命令，返回 stdout/stderr 与退出码。参数 command 为完整命令行，支持管道、重定向、多命令。可用 apk add <包> 安装软件（如 python3、nodejs、npm），再运行 python3 -c、node -e、npm 等。示例：apk add python3 && python3 -c 'print(1+1)'、ls -la /、cat /etc/os-release。工作目录为 /root。注意：破坏性命令会被安全策略拒绝。",
                    source: .linux,
                    parametersSchema: "{\"type\":\"object\",\"properties\":{\"command\":{\"type\":\"string\",\"description\":\"要执行的 Linux 命令，如 ls -l / 或 echo hello\"}},\"required\":[\"command\"]}"
                )
            ],
            commands: [],
            promptSnippet: nil,
            permissions: [],
            networkDomains: [],
            hooks: [],
            contextProviders: []
        )
    ]
}
