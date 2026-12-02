//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation

/// 插件能力声明。安装时向用户展示，便于判断风险；P0 不强制校验。
enum PluginCapability: String, Codable, CaseIterable, Identifiable, Sendable {
    case localTool = "local_tool"
    case remoteTool = "remote_tool"
    case script = "script"
    case prompt = "prompt"
    case command = "command"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .localTool: return "本地工具"
        case .remoteTool: return "远程调度"
        case .script: return "脚本"
        case .prompt: return "提示词片段"
        case .command: return "快捷指令"
        }
    }
}

/// 插件来源：随 App 内置 / 用户导入 / URL 安装。
enum PluginSource: String, Codable, Sendable {
    case bundled
    case imported
    case url

    var title: String {
        switch self {
        case .bundled: return "内置"
        case .imported: return "导入"
        case .url: return "链接"
        }
    }
}

/// 插件清单（声明式，纯数据）：描述插件贡献的工具、提示词与快捷指令。
/// 这是 ISH 插件系统的核心——插件不含可执行代码，只声明能力，
/// 由 PluginService 把贡献合并进 AppState 的 tools / promptTemplates / systemPrompt。
struct PluginManifest: Identifiable, Codable, Hashable, Sendable {
    /// 稳定唯一标识（建议反向域名，如 com.example.ish.web）。用于去重与升级判定。
    let id: String
    var name: String
    var version: String
    var author: String?
    var pluginDescription: String
    var capabilities: [PluginCapability]
    /// 贡献的工具定义（复用 ToolDefinition，local/remote 后端）。
    var tools: [ToolDefinition]
    /// 贡献的快捷指令模板（复用 PromptTemplate）。
    var commands: [PromptTemplate]
    /// 追加到系统提示词的片段。多插件以换行拼接，顺序按安装顺序。
    var promptSnippet: String?

    enum CodingKeys: String, CodingKey {
        case id, name, version, author, pluginDescription
        case capabilities, tools, commands, promptSnippet
    }

    init(
        id: String,
        name: String,
        version: String = "1.0",
        author: String? = nil,
        pluginDescription: String = "",
        capabilities: [PluginCapability] = [],
        tools: [ToolDefinition] = [],
        commands: [PromptTemplate] = [],
        promptSnippet: String? = nil
    ) {
        self.id = id
        self.name = name
        self.version = version
        self.author = author
        self.pluginDescription = pluginDescription
        self.capabilities = capabilities
        self.tools = tools
        self.commands = commands
        self.promptSnippet = promptSnippet
    }

    /// 自定义解码：所有字段缺失时用安全默认值，保证第三方清单缺字段也能导入。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        version = try c.decodeIfPresent(String.self, forKey: .version) ?? "1.0"
        author = try c.decodeIfPresent(String.self, forKey: .author)
        pluginDescription = try c.decodeIfPresent(String.self, forKey: .pluginDescription) ?? ""
        capabilities = try c.decodeIfPresent([PluginCapability].self, forKey: .capabilities) ?? []
        tools = try c.decodeIfPresent([ToolDefinition].self, forKey: .tools) ?? []
        commands = try c.decodeIfPresent([PromptTemplate].self, forKey: .commands) ?? []
        promptSnippet = try c.decodeIfPresent(String.self, forKey: .promptSnippet)
    }

    /// 实际声明的能力：若清单未显式填写，按贡献内容推断，避免导入后能力展示为空。
    var effectiveCapabilities: [PluginCapability] {
        if !capabilities.isEmpty { return capabilities }
        var result: [PluginCapability] = []
        if tools.contains(where: { $0.source == .local }) { result.append(.localTool) }
        if tools.contains(where: { $0.source == .remote }) { result.append(.remoteTool) }
        if tools.contains(where: { $0.source == .script }) { result.append(.script) }
        if promptSnippet != nil, !(promptSnippet?.isEmpty ?? true) { result.append(.prompt) }
        if !commands.isEmpty { result.append(.command) }
        return result
    }
}

/// 已安装插件：清单 + 运行时状态。单独的 id 便于列表稳定标识与持久化。
struct InstalledPlugin: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var manifest: PluginManifest
    var isEnabled: Bool
    var installedAt: Date
    var source: PluginSource
    /// 是否授权执行脚本工具：默认关闭，含脚本的插件必须用户显式授权后脚本工具才生效。
    var scriptAuthorized: Bool

    /// 该插件是否包含脚本工具。
    var containsScriptTool: Bool {
        manifest.tools.contains { $0.source == .script && $0.isEnabled }
    }

    init(
        id: UUID = UUID(),
        manifest: PluginManifest,
        isEnabled: Bool = true,
        installedAt: Date = Date(),
        source: PluginSource = .imported,
        scriptAuthorized: Bool = false
    ) {
        self.id = id
        self.manifest = manifest
        self.isEnabled = isEnabled
        self.installedAt = installedAt
        self.source = source
        self.scriptAuthorized = scriptAuthorized
    }

    enum CodingKeys: String, CodingKey {
        case id, manifest, isEnabled, installedAt, source, scriptAuthorized
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        manifest = try c.decode(PluginManifest.self, forKey: .manifest)
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        installedAt = try c.decodeIfPresent(Date.self, forKey: .installedAt) ?? Date()
        source = try c.decodeIfPresent(PluginSource.self, forKey: .source) ?? .imported
        scriptAuthorized = try c.decodeIfPresent(Bool.self, forKey: .scriptAuthorized) ?? false
    }
}
