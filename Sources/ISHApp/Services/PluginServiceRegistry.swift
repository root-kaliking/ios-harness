//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation

/// 插件服务注册表（P4）：收集当前会话内已启用插件暴露的服务，
/// 供脚本通过 ish.service.call(name, argsJSON) 跨插件复用能力。
///
/// 安全边界：
/// - 仅全局已启用且会话未禁用的插件服务可见。
/// - 脚本类服务要求服务提供插件已授权脚本执行。
/// - 调用深度上限防止服务互相递归导致栈溢出。
enum PluginServiceRegistry {

    struct RegisteredService {
        let plugin: InstalledPlugin
        let service: PluginServiceDefinition
    }

    private static let maxCallDepth = 4

    /// 在给定会话内按名查找服务（同名时先安装者优先）。
    @MainActor
    static func lookup(name: String, sessionID: UUID?, appState: AppState) -> RegisteredService? {
        let plugins: [InstalledPlugin]
        if let sessionID {
            plugins = appState.pluginsActive(in: sessionID)
        } else {
            plugins = appState.installedPlugins.filter { $0.isEnabled }
        }
        for plugin in plugins {
            if let service = plugin.manifest.services.first(where: { $0.name == name }) {
                if service.source == .script && !plugin.scriptAuthorized { continue }
                return RegisteredService(plugin: plugin, service: service)
            }
        }
        return nil
    }

    /// 列出会话内所有可见服务名（供 UI 展示与调试）。
    @MainActor
    static func availableNames(sessionID: UUID?, appState: AppState) -> [String] {
        let plugins: [InstalledPlugin]
        if let sessionID {
            plugins = appState.pluginsActive(in: sessionID)
        } else {
            plugins = appState.installedPlugins.filter { $0.isEnabled }
        }
        return plugins.flatMap { plugin in
            plugin.manifest.services
                .filter { $0.source != .script || plugin.scriptAuthorized }
                .map(\.name)
        }
    }

    /// 调用服务，返回字符串结果。递归调用通过 ScriptBridgeConfig 注入的 handler 实现。
    @MainActor
    static func call(
        name: String,
        arguments: [String: Any],
        sessionID: UUID?,
        appState: AppState,
        depth: Int = 0
    ) async -> String {
        guard depth < maxCallDepth else { return "服务调用层级过深（上限 \(maxCallDepth)）。" }
        guard let registered = lookup(name: name, sessionID: sessionID, appState: appState) else {
            return "服务「\(name)」不存在或未授权。"
        }
        let service = registered.service
        let plugin = registered.plugin

        switch service.source {
        case .local:
            return localService(service.localKind, arguments: arguments)

        case .script:
            let config = ScriptBridgeConfig(
                grantedPermissions: Set(plugin.grantedPermissions),
                networkDomains: Set(plugin.manifest.networkDomains),
                sandboxDirectory: PluginHookService.sandboxDirectory(for: plugin),
                pluginID: plugin.manifest.id,
                serviceCallHandler: { nestedName, nestedArgs in
                    // 脚本在后台线程同步调用，这里用 semaphore 等待主线程的 async 调用完成。
                    callSync(name: nestedName, arguments: nestedArgs, sessionID: sessionID, appState: appState, depth: depth + 1)
                }
            )
            do {
                return try await JSScriptExecutor.execute(
                    code: service.scriptCode,
                    args: arguments,
                    timeout: service.timeout,
                    config: config
                )
            } catch {
                LogService.shared.warning("服务 \(name) 脚本失败：\(error.localizedDescription)", subsystem: "Service")
                return "服务脚本执行失败：\(error.localizedDescription)"
            }

        case .remote:
            guard let url = URL(string: service.remoteEndpoint.trimmingCharacters(in: .whitespaces)),
                  ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
                return "服务「\(name)」地址无效。"
            }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = min(max(service.timeout, 1), 60)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            for (key, value) in service.remoteHeaders where !key.isEmpty {
                request.setValue(value, forHTTPHeaderField: key)
            }
            request.httpBody = try? JSONSerialization.data(withJSONObject: arguments)
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                    return "服务「\(name)」远程返回错误。"
                }
                return String((String(data: data, encoding: .utf8) ?? "").prefix(16_000))
            } catch {
                return "服务「\(name)」远程请求失败：\(error.localizedDescription)"
            }
        }
    }

    /// 同步包装服务调用，供脚本桥接的同步闭包使用。
    /// 脚本总在后台线程执行，因此这里同步派发到主线程执行 async 调用并等待。
    /// 用非隔离的私有方法避免在 @MainActor 上下文中 semaphore 死锁。
    static func callSync(
        name: String,
        arguments: [String: Any],
        sessionID: UUID?,
        appState: AppState,
        depth: Int = 0
    ) -> String {
        let box = SyncStringBox()
        let semaphore = DispatchSemaphore(value: 0)
        DispatchQueue.main.async {
            Task { @MainActor in
                let value = await call(name: name, arguments: arguments, sessionID: sessionID, appState: appState, depth: depth)
                box.set(value)
                semaphore.signal()
            }
        }
        _ = semaphore.wait(timeout: .now() + 30)
        return box.get() ?? "服务调用失败。"
    }

    private static func localService(_ kind: String, arguments: [String: Any]) -> String {
        switch kind {
        case "echo":
            return arguments["text"] as? String ?? ""
        case "uppercase":
            return (arguments["text"] as? String ?? "").uppercased()
        default:
            return ""
        }
    }
}

/// 线程安全字符串结果盒，供脚本同步桥接跨并发闭包传递结果。
final class SyncStringBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?
    func set(_ newValue: String) { lock.lock(); defer { lock.unlock() }; value = newValue }
    func get() -> String? { lock.lock(); defer { lock.unlock() }; return value }
}
