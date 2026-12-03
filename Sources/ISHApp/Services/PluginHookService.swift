//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation

/// 事件钩子执行服务（P3）。
///
/// 职责：在消息生命周期节点（用户消息、请求前、工具结果、回复完成、出错、会话创建）
/// 依次执行已启用插件声明的钩子，并把结果归并为一个 PluginHookResult：
/// - replacement：非空时替换当前文本（如改写用户消息、过滤工具结果）。
/// - appendSystem：追加到系统提示词的片段（如注入动态规则、记忆）。
///
/// 安全边界：
/// - 脚本钩子需用户已授予该插件「脚本执行」授权；能力函数按已授予权限注入。
/// - 远程钩子向清单声明的地址发起请求，响应截断以防撑爆上下文。
/// - 单个钩子失败不影响其他钩子与对话主流程，失败仅记日志。
enum PluginHookService {

    /// 过滤出某事件下可执行的钩子：全局启用 + 会话作用域 + 脚本授权。
    @MainActor
    static func executableHooks(
        event: PluginHookEvent,
        in sessionID: UUID?,
        appState: AppState
    ) -> [(plugin: InstalledPlugin, hook: PluginHook)] {
        let plugins: [InstalledPlugin]
        if let sessionID {
            plugins = appState.pluginsActive(in: sessionID)
        } else {
            plugins = appState.installedPlugins.filter { $0.isEnabled }
        }
        return plugins.flatMap { plugin in
            plugin.manifest.hooks
                .filter { $0.event == event }
                .compactMap { hook -> (InstalledPlugin, PluginHook)? in
                    if hook.action.kind == .script && !plugin.scriptAuthorized { return nil }
                    return (plugin, hook)
                }
        }
    }

    /// 执行给定事件的所有钩子，归并结果。纯异步，可在 ViewModel 的 Task 中 await。
    /// - parameter sessionID: 会话作用域；nil 时用全局插件。
    /// - parameter context: 传给钩子的上下文快照。
    /// - parameter appState: 读取插件状态与授权。
    @MainActor
    static func run(
        event: PluginHookEvent,
        sessionID: UUID?,
        context: PluginHookContext,
        appState: AppState
    ) async -> PluginHookResult {
        let hooks = executableHooks(event: event, in: sessionID, appState: appState)
        guard !hooks.isEmpty else { return PluginHookResult() }

        var result = PluginHookResult()
        var currentContext = context

        for (plugin, hook) in hooks {
            do {
                let output: String
                switch hook.action.kind {
                case .script:
                    output = try await executeScriptHook(plugin: plugin, hook: hook, context: currentContext, appState: appState)
                case .remote:
                    output = try await executeRemoteHook(plugin: plugin, hook: hook, context: currentContext)
                }

                let parsed = parseHookOutput(output)
                if let replacement = parsed.replacement, !replacement.isEmpty {
                    // 改写类钩子：更新结果，同时把改写后的文本带入后续钩子上下文。
                    result.replacement = replacement
                    applyReplacement(replacement, to: &currentContext, for: event)
                }
                result.appendSystem.append(contentsOf: parsed.appendSystem)
            } catch {
                LogService.shared.warning(
                    "钩子 \(hook.event.rawValue) 执行失败（插件 \(plugin.manifest.name)）：\(error.localizedDescription)",
                    subsystem: "Hook"
                )
            }
        }
        return result
    }

    // MARK: - 执行后端

    @MainActor
    private static func executeScriptHook(
        plugin: InstalledPlugin,
        hook: PluginHook,
        context: PluginHookContext,
        appState: AppState
    ) async throws -> String {
        let args = hookContextDictionary(context)
        let sandbox = sandboxDirectory(for: plugin)
        let config = ScriptBridgeConfig(
            grantedPermissions: Set(plugin.grantedPermissions),
            networkDomains: Set(plugin.manifest.networkDomains),
            sandboxDirectory: sandbox,
            pluginID: plugin.manifest.id,
            serviceCallHandler: { name, serviceArgs in
                // 脚本在后台线程同步调用，转主线程 async 执行并等待。
                let semaphore = DispatchSemaphore(value: 0)
                let box = SyncStringBox()
                DispatchQueue.main.async {
                    let value = PluginServiceRegistry.callSync(
                        name: name, arguments: serviceArgs, sessionID: nil, appState: appState
                    )
                    box.set(value)
                    semaphore.signal()
                }
                _ = semaphore.wait(timeout: .now() + 30)
                return box.get() ?? "服务调用失败。"
            }
        )
        return try await JSScriptExecutor.execute(
            code: hook.action.scriptCode,
            args: args,
            timeout: hook.action.timeout,
            config: config
        )
    }

    private static func executeRemoteHook(
        plugin: InstalledPlugin,
        hook: PluginHook,
        context: PluginHookContext
    ) async throws -> String {
        guard let url = URL(string: hook.action.remoteEndpoint.trimmingCharacters(in: .whitespaces)),
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            throw PluginError.invalidEndpoint(hook.action.remoteEndpoint)
        }
        var request = URLRequest(url: url)
        request.httpMethod = hook.action.remoteMethod.title
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = min(max(hook.action.timeout, 1), 60)
        for (key, value) in hook.action.remoteHeaders where !key.isEmpty {
            request.setValue(value, forHTTPHeaderField: key)
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        request.httpBody = try? encoder.encode(context)

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw PluginError.invalidHook("远程返回 HTTP \(http.statusCode)")
        }
        return String((String(data: data, encoding: .utf8) ?? "").prefix(32_000))
    }

    // MARK: - 输出解析

    /// 钩子返回值支持三种形态：
    /// 1) 纯字符串 → replacement
    /// 2) JSON { "replace": "...", "appendSystem": "..." 或 ["..."] }
    /// 3) JSON { "system": "..." } → appendSystem
    private static func parseHookOutput(_ raw: String) -> (replacement: String?, appendSystem: [String]) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = trimmed.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (trimmed, [])
        }

        var replacement: String? = object["replace"] as? String
        if replacement?.isEmpty == true { replacement = nil }

        var additions: [String] = []
        if let single = object["appendSystem"] as? String, !single.isEmpty {
            additions.append(single)
        } else if let list = object["appendSystem"] as? [String] {
            additions.append(contentsOf: list.filter { !$0.isEmpty })
        }
        if let system = object["system"] as? String, !system.isEmpty {
            additions.append(system)
        }
        return (replacement, additions)
    }

    /// 把改写结果应用到上下文，供后续钩子看到前序钩子的改写。
    private static func applyReplacement(_ value: String, to context: inout PluginHookContext, for event: PluginHookEvent) {
        switch event {
        case .onUserMessage: context.userText = value
        case .onToolResult: context.toolResult = value
        case .onAssistantMessage: context.assistantText = value
        case .onError: context.errorMessage = value
        default: break
        }
    }

    // MARK: - 工具

    private static func hookContextDictionary(_ context: PluginHookContext) -> [String: Any] {
        var dict: [String: Any] = [
            "event": context.event.rawValue,
            "sessionID": context.sessionID,
            "userText": context.userText,
            "assistantText": context.assistantText,
            "toolName": context.toolName,
            "toolResult": context.toolResult,
            "errorMessage": context.errorMessage,
            "modelName": context.modelName
        ]
        return dict
    }

    /// 插件脚本沙箱目录：Documents/ish-plugin-data/<manifest.id（合法的用于文件名）>。
    static func sandboxDirectory(for plugin: InstalledPlugin) -> URL? {
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return nil }
        let safeName = plugin.manifest.id.replacingOccurrences(of: "/", with: "_")
        let root = docs.appendingPathComponent("ish-plugin-data").appendingPathComponent(safeName)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
}
