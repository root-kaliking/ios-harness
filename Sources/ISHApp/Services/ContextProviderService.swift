//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation
import UIKit

/// 上下文提供者服务（P3）。
/// 用户在输入框输入 @trigger 时，插件可动态提供剪贴板、日期、脚本或远程内容，
/// 作为一段文本插入到待发送消息中（以引用块标注来源，便于用户审阅）。
enum ContextProviderService {

    /// 某个会话内所有可用的提供者（含触发词与展示信息）。
    @MainActor
    static func available(in sessionID: UUID?, appState: AppState) -> [(plugin: InstalledPlugin, provider: ContextProviderDefinition)] {
        if let sessionID {
            return appState.effectiveContextProviders(in: sessionID)
        }
        return appState.installedPlugins.filter { $0.isEnabled }.flatMap { plugin in
            plugin.manifest.contextProviders.compactMap { provider -> (InstalledPlugin, ContextProviderDefinition)? in
                if provider.source == .script && !plugin.scriptAuthorized { return nil }
                return (plugin, provider)
            }
        }
    }

    /// 内置提供者：无需插件，始终可用（clipboard / currentDate）。
    static let builtIns: [ContextProviderDefinition] = [
        ContextProviderDefinition(
            trigger: "clipboard",
            title: "剪贴板",
            providerDescription: "插入当前剪贴板文本",
            source: .local,
            localKind: "clipboard"
        ),
        ContextProviderDefinition(
            trigger: "date",
            title: "当前日期",
            providerDescription: "插入当前日期与时间",
            source: .local,
            localKind: "currentDate"
        )
    ]

    /// 解析某段输入文本末尾的 @trigger，返回匹配的提供者。
    /// 规则：从末尾向前找到最近的空格/@，提取 @ 后的连续合法字符。
    @MainActor
    static func resolveTrigger(in text: String, sessionID: UUID?, appState: AppState) -> (plugin: InstalledPlugin?, provider: ContextProviderDefinition)? {
        guard let atIndex = text.lastIndex(of: "@") else { return nil }
        let after = text[text.index(after: atIndex)...]
        // 触发词不得含空格或换行。
        guard !after.contains(where: { $0.isWhitespace || $0.isNewline }) else { return nil }
        let query = String(after).lowercased()

        // 内置优先。
        if let builtIn = builtIns.first(where: { $0.trigger.lowercased().hasPrefix(query) }) {
            return (nil, builtIn)
        }
        for entry in available(in: sessionID, appState: appState) {
            if entry.provider.trigger.lowercased().hasPrefix(query) {
                return (entry.plugin, entry.provider)
            }
        }
        return nil
    }

    /// 获取提供者内容。返回带来源标注的引用文本，供插入输入框。
    @MainActor
    static func content(
        for provider: ContextProviderDefinition,
        plugin: InstalledPlugin?,
        query: String,
        appState: AppState
    ) async -> String {
        let raw: String
        switch provider.source {
        case .local:
            raw = localContent(provider.localKind)
        case .script:
            raw = await scriptContent(provider: provider, plugin: plugin, query: query, appState: appState)
        case .remote:
            raw = await remoteContent(provider: provider, query: query)
        }

        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let sourceName = provider.title.isEmpty ? provider.trigger : provider.title
        return "【上下文：\(sourceName)】\n\(trimmed)\n【/上下文】"
    }

    // MARK: - 后端实现

    private static func localContent(_ kind: String) -> String {
        switch kind {
        case "clipboard":
            if Thread.isMainThread {
                return UIPasteboard.general.string ?? ""
            }
            var text = ""
            DispatchQueue.main.sync { text = UIPasteboard.general.string ?? "" }
            return text
        case "currentDate":
            let formatter = DateFormatter()
            formatter.dateStyle = .full
            formatter.timeStyle = .medium
            formatter.locale = Locale(identifier: "zh_CN")
            return formatter.string(from: Date())
        default:
            return ""
        }
    }

    @MainActor
    private static func scriptContent(
        provider: ContextProviderDefinition,
        plugin: InstalledPlugin?,
        query: String,
        appState: AppState
    ) async -> String {
        guard let plugin else { return "" }
        let config = ScriptBridgeConfig(
            grantedPermissions: Set(plugin.grantedPermissions),
            networkDomains: Set(plugin.manifest.networkDomains),
            sandboxDirectory: PluginHookService.sandboxDirectory(for: plugin),
            pluginID: plugin.manifest.id,
            serviceCallHandler: { name, serviceArgs in
                let box = SyncStringBox()
                let semaphore = DispatchSemaphore(value: 0)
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
        do {
            return try await JSScriptExecutor.execute(
                code: provider.scriptCode,
                args: ["query": query],
                timeout: provider.timeout,
                config: config
            )
        } catch {
            LogService.shared.warning("上下文提供者脚本失败：\(error.localizedDescription)", subsystem: "Context")
            return ""
        }
    }

    private static func remoteContent(provider: ContextProviderDefinition, query: String) async -> String {
        guard let url = URL(string: provider.remoteEndpoint.trimmingCharacters(in: .whitespaces)),
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return "" }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = min(max(provider.timeout, 1), 60)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (key, value) in provider.remoteHeaders where !key.isEmpty {
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["query": query])
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return "" }
            return String((String(data: data, encoding: .utf8) ?? "").prefix(32_000))
        } catch {
            LogService.shared.warning("上下文提供者远程请求失败：\(error.localizedDescription)", subsystem: "Context")
            return ""
        }
    }
}
