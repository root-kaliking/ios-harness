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
    case hook = "hook"
    case contextProvider = "context_provider"
    case service = "service"
    case linuxTool = "linux_tool"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .localTool: return "本地工具"
        case .remoteTool: return "远程调度"
        case .script: return "脚本"
        case .prompt: return "提示词片段"
        case .command: return "快捷指令"
        case .hook: return "事件钩子"
        case .contextProvider: return "上下文提供者"
        case .service: return "可复用服务"
        case .linuxTool: return "Linux 命令"
        }
    }
}

/// 插件可申请的危险能力。默认一律不授予，安装后由用户在插件详情逐项开启。
/// 脚本桥接按已授予集合注入对应函数，未授予时对应函数不存在（调用即报 JS 错误）。
enum PluginPermission: String, Codable, CaseIterable, Identifiable, Sendable {
    case fileSystem = "file_system"
    case network = "network"
    case clipboard = "clipboard"
    case share = "share"
    case defaults = "defaults"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fileSystem: return "插件沙箱文件读写"
        case .network: return "脚本网络访问"
        case .clipboard: return "读取剪贴板"
        case .share: return "系统分享"
        case .defaults: return "本地偏好存储"
        }
    }

    var icon: String {
        switch self {
        case .fileSystem: return "folder"
        case .network: return "globe"
        case .clipboard: return "doc.on.clipboard"
        case .share: return "square.and.arrow.up"
        case .defaults: return "archivebox"
        }
    }

    var detail: String {
        switch self {
        case .fileSystem: return "脚本可在专属沙箱目录读写文件，其他插件与系统文件不可访问。"
        case .network: return "脚本可访问清单声明的白名单域名；未声明的域名会被拒绝。"
        case .clipboard: return "脚本可读取当前剪贴板文本。"
        case .share: return "脚本可把文本提交到系统分享面板。"
        case .defaults: return "脚本可在独立命名空间保存少量键值对。"
        }
    }
}

/// 事件钩子触发点。钩子在对应节点执行，可纯观察，也可返回替换文本或追加系统提示词。
enum PluginHookEvent: String, Codable, CaseIterable, Sendable {
    case onSessionCreate = "on_session_create"
    case onUserMessage = "on_user_message"
    case onBeforeRequest = "on_before_request"
    case onToolResult = "on_tool_result"
    case onAssistantMessage = "on_assistant_message"
    case onError = "on_error"

    var title: String {
        switch self {
        case .onSessionCreate: return "会话创建"
        case .onUserMessage: return "用户消息"
        case .onBeforeRequest: return "请求前"
        case .onToolResult: return "工具结果"
        case .onAssistantMessage: return "回复完成"
        case .onError: return "出错"
        }
    }
}

/// 钩子动作的执行方式：本地脚本或远程 HTTP。
enum PluginActionKind: String, Codable, Sendable {
    case script
    case remote
}

/// 钩子动作配置。脚本约定 run(args) 返回字符串或 {replace,appendSystem} 对象；
/// 远程以 POST 发送 HookContext JSON，响应同样支持纯文本或上述对象。
struct PluginHookAction: Codable, Hashable, Sendable {
    var kind: PluginActionKind = .script
    var scriptCode: String = ""
    var remoteEndpoint: String = ""
    var remoteMethod: ToolHTTPMethod = .post
    var remoteHeaders: [String: String] = [:]
    var timeout: TimeInterval = 5

    enum CodingKeys: String, CodingKey {
        case kind, scriptCode, remoteEndpoint, remoteMethod, remoteHeaders, timeout
    }

    init(
        kind: PluginActionKind = .script,
        scriptCode: String = "",
        remoteEndpoint: String = "",
        remoteMethod: ToolHTTPMethod = .post,
        remoteHeaders: [String: String] = [:],
        timeout: TimeInterval = 5
    ) {
        self.kind = kind
        self.scriptCode = scriptCode
        self.remoteEndpoint = remoteEndpoint
        self.remoteMethod = remoteMethod
        self.remoteHeaders = remoteHeaders
        self.timeout = timeout
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decodeIfPresent(PluginActionKind.self, forKey: .kind) ?? .script
        scriptCode = try c.decodeIfPresent(String.self, forKey: .scriptCode) ?? ""
        remoteEndpoint = try c.decodeIfPresent(String.self, forKey: .remoteEndpoint) ?? ""
        remoteMethod = try c.decodeIfPresent(ToolHTTPMethod.self, forKey: .remoteMethod) ?? .post
        remoteHeaders = try c.decodeIfPresent([String: String].self, forKey: .remoteHeaders) ?? [:]
        timeout = try c.decodeIfPresent(TimeInterval.self, forKey: .timeout) ?? 5
    }
}

/// 单条事件钩子。
struct PluginHook: Codable, Hashable, Sendable, Identifiable {
    let id: UUID
    var event: PluginHookEvent
    var action: PluginHookAction
    var hookDescription: String

    enum CodingKeys: String, CodingKey {
        case id, event, action, hookDescription
    }

    init(
        id: UUID = UUID(),
        event: PluginHookEvent,
        action: PluginHookAction = PluginHookAction(),
        hookDescription: String = ""
    ) {
        self.id = id
        self.event = event
        self.action = action
        self.hookDescription = hookDescription
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        event = try c.decode(PluginHookEvent.self, forKey: .event)
        action = try c.decodeIfPresent(PluginHookAction.self, forKey: .action) ?? PluginHookAction()
        hookDescription = try c.decodeIfPresent(String.self, forKey: .hookDescription) ?? ""
    }
}

/// 上下文提供者的后端类型。
enum ContextProviderSource: String, Codable, Sendable {
    case local
    case script
    case remote
}

/// 上下文提供者：用户在输入框输入 @trigger 时可插入其返回的动态内容。
struct ContextProviderDefinition: Codable, Hashable, Sendable, Identifiable {
    let id: UUID
    /// 触发词，不带 @，如 file / clipboard / today。
    var trigger: String
    var title: String
    var providerDescription: String
    var source: ContextProviderSource
    /// source == .local 时引用的内置提供者名（clipboard / currentDate）。
    var localKind: String
    var scriptCode: String
    var remoteEndpoint: String
    var remoteHeaders: [String: String]
    var timeout: TimeInterval

    enum CodingKeys: String, CodingKey {
        case id, trigger, title, providerDescription, source, localKind
        case scriptCode, remoteEndpoint, remoteHeaders, timeout
    }

    init(
        id: UUID = UUID(),
        trigger: String = "",
        title: String = "",
        providerDescription: String = "",
        source: ContextProviderSource = .local,
        localKind: String = "clipboard",
        scriptCode: String = "",
        remoteEndpoint: String = "",
        remoteHeaders: [String: String] = [:],
        timeout: TimeInterval = 5
    ) {
        self.id = id
        self.trigger = trigger
        self.title = title
        self.providerDescription = providerDescription
        self.source = source
        self.localKind = localKind
        self.scriptCode = scriptCode
        self.remoteEndpoint = remoteEndpoint
        self.remoteHeaders = remoteHeaders
        self.timeout = timeout
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        trigger = try c.decodeIfPresent(String.self, forKey: .trigger) ?? ""
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        providerDescription = try c.decodeIfPresent(String.self, forKey: .providerDescription) ?? ""
        source = try c.decodeIfPresent(ContextProviderSource.self, forKey: .source) ?? .local
        localKind = try c.decodeIfPresent(String.self, forKey: .localKind) ?? "clipboard"
        scriptCode = try c.decodeIfPresent(String.self, forKey: .scriptCode) ?? ""
        remoteEndpoint = try c.decodeIfPresent(String.self, forKey: .remoteEndpoint) ?? ""
        remoteHeaders = try c.decodeIfPresent([String: String].self, forKey: .remoteHeaders) ?? [:]
        timeout = try c.decodeIfPresent(TimeInterval.self, forKey: .timeout) ?? 5
    }
}

/// P4：插件暴露的可复用服务。其他插件可通过 ish.service.call(name, args) 调用，
/// 实现插件间能力组合（一个插件的脚本复用另一个插件的服务）。
struct PluginServiceDefinition: Codable, Hashable, Sendable, Identifiable {
    let id: UUID
    /// 服务名（全局唯一，调用方按名查找）。
    var name: String
    var serviceDescription: String
    var source: ContextProviderSource  // .local / .script / .remote
    /// source == .local 时引用的内置服务名。
    var localKind: String
    var scriptCode: String
    var remoteEndpoint: String
    var remoteHeaders: [String: String]
    var timeout: TimeInterval

    enum CodingKeys: String, CodingKey {
        case id, name, serviceDescription, source, localKind
        case scriptCode, remoteEndpoint, remoteHeaders, timeout
    }

    init(
        id: UUID = UUID(),
        name: String = "",
        serviceDescription: String = "",
        source: ContextProviderSource = .script,
        localKind: String = "",
        scriptCode: String = "",
        remoteEndpoint: String = "",
        remoteHeaders: [String: String] = [:],
        timeout: TimeInterval = 5
    ) {
        self.id = id
        self.name = name
        self.serviceDescription = serviceDescription
        self.source = source
        self.localKind = localKind
        self.scriptCode = scriptCode
        self.remoteEndpoint = remoteEndpoint
        self.remoteHeaders = remoteHeaders
        self.timeout = timeout
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        serviceDescription = try c.decodeIfPresent(String.self, forKey: .serviceDescription) ?? ""
        source = try c.decodeIfPresent(ContextProviderSource.self, forKey: .source) ?? .script
        localKind = try c.decodeIfPresent(String.self, forKey: .localKind) ?? ""
        scriptCode = try c.decodeIfPresent(String.self, forKey: .scriptCode) ?? ""
        remoteEndpoint = try c.decodeIfPresent(String.self, forKey: .remoteEndpoint) ?? ""
        remoteHeaders = try c.decodeIfPresent([String: String].self, forKey: .remoteHeaders) ?? [:]
        timeout = try c.decodeIfPresent(TimeInterval.self, forKey: .timeout) ?? 5
    }
}

/// 传给钩子的上下文快照，脚本/远程端点据此决定行为。
struct PluginHookContext: Codable, Sendable {
    var event: PluginHookEvent
    var sessionID: String = ""
    var userText: String = ""
    var assistantText: String = ""
    var toolName: String = ""
    var toolResult: String = ""
    var errorMessage: String = ""
    var modelName: String = ""
}

/// 钩子执行结果：replacement 非空时替换原文本，appendSystem 追加到系统提示词。
struct PluginHookResult: Sendable {
    var replacement: String? = nil
    var appendSystem: [String] = []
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
    /// P3：插件申请的能力权限。默认为空，用户需在详情逐项授权后才生效。
    var permissions: [PluginPermission]
    /// P3：脚本网络访问白名单域名（仅 permissions 含 .network 时有意义）。
    var networkDomains: [String]
    /// P3：声明式事件钩子，在消息生命周期节点执行。
    var hooks: [PluginHook]
    /// P3：上下文提供者，用户在输入框以 @trigger 插入动态内容。
    var contextProviders: [ContextProviderDefinition]
    /// P4：插件暴露的可复用服务，供其他插件脚本调用。
    var services: [PluginServiceDefinition]

    enum CodingKeys: String, CodingKey {
        case id, name, version, author, pluginDescription
        case capabilities, tools, commands, promptSnippet
        case permissions, networkDomains, hooks, contextProviders, services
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
        promptSnippet: String? = nil,
        permissions: [PluginPermission] = [],
        networkDomains: [String] = [],
        hooks: [PluginHook] = [],
        contextProviders: [ContextProviderDefinition] = [],
        services: [PluginServiceDefinition] = []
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
        self.permissions = permissions
        self.networkDomains = networkDomains
        self.hooks = hooks
        self.contextProviders = contextProviders
        self.services = services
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
        permissions = try c.decodeIfPresent([PluginPermission].self, forKey: .permissions) ?? []
        networkDomains = try c.decodeIfPresent([String].self, forKey: .networkDomains) ?? []
        hooks = try c.decodeIfPresent([PluginHook].self, forKey: .hooks) ?? []
        contextProviders = try c.decodeIfPresent([ContextProviderDefinition].self, forKey: .contextProviders) ?? []
        services = try c.decodeIfPresent([PluginServiceDefinition].self, forKey: .services) ?? []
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
        if !hooks.isEmpty { result.append(.hook) }
        if !contextProviders.isEmpty { result.append(.contextProvider) }
        if !services.isEmpty { result.append(.service) }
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
    /// P3：用户已授予的危险能力。默认为空，须逐项显式开启。
    var grantedPermissions: [PluginPermission]

    /// 该插件是否包含脚本工具。
    var containsScriptTool: Bool {
        manifest.tools.contains { $0.source == .script && $0.isEnabled }
    }

    /// 插件贡献中是否存在脚本类代码（工具脚本 / 钩子脚本 / 脚本上下文提供者）。
    /// 统一作为「脚本执行授权」的判定依据，避免只授权了工具脚本却放行钩子脚本。
    var containsAnyScript: Bool {
        containsScriptTool
            || manifest.tools.contains { $0.source == .wasm && $0.isEnabled }
            || manifest.tools.contains { $0.source == .linux && $0.isEnabled }
            || manifest.hooks.contains { $0.action.kind == .script }
            || manifest.contextProviders.contains { $0.source == .script }
            || manifest.services.contains { $0.source == .script }
    }

    /// 是否已授予某项能力。
    func hasPermission(_ permission: PluginPermission) -> Bool {
        grantedPermissions.contains(permission)
    }

    init(
        id: UUID = UUID(),
        manifest: PluginManifest,
        isEnabled: Bool = true,
        installedAt: Date = Date(),
        source: PluginSource = .imported,
        scriptAuthorized: Bool = false,
        grantedPermissions: [PluginPermission] = []
    ) {
        self.id = id
        self.manifest = manifest
        self.isEnabled = isEnabled
        self.installedAt = installedAt
        self.source = source
        self.scriptAuthorized = scriptAuthorized
        self.grantedPermissions = grantedPermissions
    }

    enum CodingKeys: String, CodingKey {
        case id, manifest, isEnabled, installedAt, source, scriptAuthorized, grantedPermissions
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        manifest = try c.decode(PluginManifest.self, forKey: .manifest)
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        installedAt = try c.decodeIfPresent(Date.self, forKey: .installedAt) ?? Date()
        source = try c.decodeIfPresent(PluginSource.self, forKey: .source) ?? .imported
        scriptAuthorized = try c.decodeIfPresent(Bool.self, forKey: .scriptAuthorized) ?? false
        grantedPermissions = try c.decodeIfPresent([PluginPermission].self, forKey: .grantedPermissions) ?? []
    }
}
