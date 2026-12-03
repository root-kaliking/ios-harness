//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation
import JavaScriptCore
import UIKit

/// 脚本桥接配置（P3）：携带用户已授予的权限、网络白名单、插件沙箱目录与标识。
/// 未授予的权限对应的桥接函数不会注入到 JSContext，脚本调用即抛错。
struct ScriptBridgeConfig {
    var grantedPermissions: Set<PluginPermission> = []
    var networkDomains: Set<String> = []
    /// 插件专属沙箱目录（fileSystem 权限下的读写根）。
    var sandboxDirectory: URL?
    /// 插件标识，用于 defaults 命名空间隔离。
    var pluginID: String = ""
    /// 脚本发起系统分享时的回调（在主线程执行）。
    var shareHandler: ((String) -> Void)?
    /// P4：脚本调用其他插件服务的桥接 (服务名, 参数字典) -> 结果字符串。
    var serviceCallHandler: ((String, [String: Any]) -> String)?
}

/// 脚本桥接通知：share 能力触发时广播，App 层监听后弹出系统分享面板。
extension Notification.Name {
    static let ishScriptShareRequest = Notification.Name("ish.script.share.request")
}

/// 脚本执行错误。统一对外暴露可读文案。
enum ScriptExecutionError: LocalizedError {
    case emptyCode
    case missingRunFunction
    case runtime(String)
    case timeout
    case invalidResult

    var errorDescription: String? {
        switch self {
        case .emptyCode: return "脚本代码为空。"
        case .missingRunFunction: return "脚本未定义全局函数 run(args)。"
        case .runtime(let detail): return "脚本运行出错：\(detail)"
        case .timeout: return "脚本执行超时，已停止等待（脚本可能仍在后台运行至结束）。"
        case .invalidResult: return "脚本返回值无法转换为文本。"
        }
    }
}

/// 脚本引擎状态：JIT 是否可用取决于 TrollStore 是否开启 dynamic-codesigning，
/// App 侧通过构建时注入的标志给出声明状态，实际运行由系统决定（不可用则 JSCore 自动降级解释器）。
enum JSEngineStatus {
    case jitDeclared
    case interpreterOnly

    var title: String {
        switch self {
        case .jitDeclared: return "JIT 已声明（TrollStore 开启后生效）"
        case .interpreterOnly: return "仅解释器模式"
        }
    }

    var detail: String {
        switch self {
        case .jitDeclared:
            return "构建已声明 dynamic-codesigning 权限。若你在 TrollStore 中开启了 JIT，JavaScriptCore 会以 JIT 模式运行，计算密集型脚本更快；未开启则自动降级解释执行，功能不受影响。"
        case .interpreterOnly:
            return "当前构建未声明 JIT 权限，JavaScriptCore 以解释模式运行。脚本功能完整，仅大数据量计算较慢。"
        }
    }
}

/// JavaScriptCore 脚本执行引擎（P2）。
///
/// 安全边界：
/// - 使用独立 JSVirtualMachine + JSContext，天然无 fetch / DOM / 文件系统 / Node API。
/// - 只注入受控的 `ish` 纯函数桥接（日志、时间、UUID、base64），不暴露任何原生对象。
/// - 约定脚本定义全局函数 `run(args)`，参数为对象，返回值转为字符串回填给模型。
/// - JSCore 无法中断同步脚本：采用一次性 continuation + 超时返回，避免阻塞主线程；
///   超时后脚本线程会执行到自然结束，故仅应授权可信来源的插件脚本。
enum JSScriptExecutor {

    /// 当前引擎 JIT 声明状态（读 Info.plist 构建标志，零运行时探测风险）。
    static var engineStatus: JSEngineStatus {
        let declared = Bundle.main.infoDictionary?["ISHScriptJitDeclared"] as? Bool ?? false
        return declared ? .jitDeclared : .interpreterOnly
    }

    /// 执行一次脚本。线程安全，可在任意 async 上下文 await。
    /// - parameter config: P3 桥接配置；nil 时仅注入基础纯函数（保持 P2 行为）。
    static func execute(
        code: String,
        args: [String: Any],
        timeout: TimeInterval,
        config: ScriptBridgeConfig? = nil
    ) async throws -> String {
        guard !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ScriptExecutionError.emptyCode
        }
        let clampedTimeout = min(max(timeout, 1), 60)

        return try await withCheckedThrowingContinuation { continuation in
            let gate = OnceGate(continuation: continuation)
            let queue = DispatchQueue(label: "ish.script.execute", qos: .userInitiated)
            let work = DispatchWorkItem {
                do {
                    let result = try runScript(code: code, args: args, config: config)
                    gate.resolve(.success(result))
                } catch {
                    gate.resolve(.failure(error))
                }
            }
            queue.async(execute: work)

            // 超时只让调用方停止等待；JSCore 无中断 API，脚本线程会执行到自然结束。
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + clampedTimeout) {
                gate.resolve(.failure(ScriptExecutionError.timeout))
            }
        }
    }

    // MARK: - 内部执行

    private static func runScript(code: String, args: [String: Any], config: ScriptBridgeConfig?) throws -> String {
        let vm = JSVirtualMachine()
        let context = JSContext(virtualMachine: vm)

        // 捕获语法错误与运行时异常（含显式 throw）。
        var runtimeError: String?
        context?.exceptionHandler = { _, exception in
            if let exception {
                let detail = exception.toString() ?? "未知异常"
                runtimeError = detail
                LogService.shared.error("脚本异常: \(detail)", subsystem: "Script")
            }
        }

        installBridge(in: context, config: config)

        // 1) 执行脚本主体，定义 run 等全局函数。
        context?.evaluateScript(code)
        if let runtimeError { throw ScriptExecutionError.runtime(runtimeError) }

        guard let runFunction = context?.objectForKeyedSubscript("run"),
              runFunction.isObject else {
            throw ScriptExecutionError.missingRunFunction
        }

        // 2) 用参数对象调用 run(args)，并把 string / 对象统一转成文本。
        let argsValue = JSValue(object: args, in: context!)
        let caller = context?.evaluateScript("""
        (function(a){
          var r = run(a);
          if (typeof r === 'string') return r;
          if (r === undefined) return '';
          try { return JSON.stringify(r); } catch (e) { return String(r); }
        })
        """)
        let resultValue: JSValue?
        if let argsValue {
            resultValue = caller?.call(withArguments: [argsValue])
        } else {
            resultValue = caller?.call(withArguments: [])
        }

        if let runtimeError { throw ScriptExecutionError.runtime(runtimeError) }
        guard let value = resultValue, let text = value.toString() else {
            throw ScriptExecutionError.invalidResult
        }
        // 回填结果设上限，避免超大字符串撑爆对话上下文。
        return String(text.prefix(16_000))
    }

    // MARK: - 受限桥接

    /// 注入桥接函数。基础纯函数始终可用；能力函数仅当用户已授予对应权限时才注入。
    /// 未注入的函数在 JS 中调用会得到 undefined，脚本需自行判空。
    private static func installBridge(in context: JSContext?, config: ScriptBridgeConfig?) {
        guard let context else { return }

        let bridge = JSValue(newObjectIn: context)!
        bridge.setObject(makeLogFunction(context: context), forKeyedSubscript: NSString(string: "log"))
        bridge.setObject(makeNowFunction(context: context), forKeyedSubscript: NSString(string: "now"))
        bridge.setObject(makeUUIDFunction(context: context), forKeyedSubscript: NSString(string: "uuid"))
        bridge.setObject(makeBase64EncodeFunction(context: context), forKeyedSubscript: NSString(string: "base64Encode"))
        bridge.setObject(makeBase64DecodeFunction(context: context), forKeyedSubscript: NSString(string: "base64Decode"))

        guard let config else {
            context.setObject(bridge, forKeyedSubscript: NSString(string: "ish"))
            return
        }

        // fileSystem：ish.fs.read(path) / write(path, text) / list()
        if config.grantedPermissions.contains(.fileSystem) {
            let fs = JSValue(newObjectIn: context)!
            fs.setObject(makeFSReadFunction(context: context, config: config), forKeyedSubscript: NSString(string: "read"))
            fs.setObject(makeFSWriteFunction(context: context, config: config), forKeyedSubscript: NSString(string: "write"))
            fs.setObject(makeFSListFunction(context: context, config: config), forKeyedSubscript: NSString(string: "list"))
            bridge.setObject(fs, forKeyedSubscript: NSString(string: "fs"))
        }

        // network：ish.net.get(url) / post(url, body) —— 仅白名单域名。
        if config.grantedPermissions.contains(.network) {
            let net = JSValue(newObjectIn: context)!
            net.setObject(makeNetRequestFunction(context: context, config: config, method: "GET"), forKeyedSubscript: NSString(string: "get"))
            net.setObject(makeNetRequestFunction(context: context, config: config, method: "POST"), forKeyedSubscript: NSString(string: "post"))
            bridge.setObject(net, forKeyedSubscript: NSString(string: "net"))
        }

        // clipboard：ish.clipboard.read()
        if config.grantedPermissions.contains(.clipboard) {
            let clipboard = JSValue(newObjectIn: context)!
            clipboard.setObject(makeClipboardReadFunction(context: context), forKeyedSubscript: NSString(string: "read"))
            bridge.setObject(clipboard, forKeyedSubscript: NSString(string: "clipboard"))
        }

        // share：ish.share(text) —— 通过通知提交给主线程 UI。
        if config.grantedPermissions.contains(.share) {
            bridge.setObject(makeShareFunction(context: context), forKeyedSubscript: NSString(string: "share"))
        }

        // defaults：ish.defaults.get(key) / set(key, value)
        if config.grantedPermissions.contains(.defaults) {
            let defaults = JSValue(newObjectIn: context)!
            defaults.setObject(makeDefaultsGetFunction(context: context, config: config), forKeyedSubscript: NSString(string: "get"))
            defaults.setObject(makeDefaultsSetFunction(context: context, config: config), forKeyedSubscript: NSString(string: "set"))
            bridge.setObject(defaults, forKeyedSubscript: NSString(string: "defaults"))
        }

        // P4 service：ish.service.call(name, argsJSON) —— 跨插件服务复用。
        // 服务调用不占用额外权限，但要求服务提供方已授权（由注册表判定）。
        if let serviceHandler = config.serviceCallHandler {
            let service = JSValue(newObjectIn: context)!
            service.setObject(makeServiceCallFunction(context: context, handler: serviceHandler), forKeyedSubscript: NSString(string: "call"))
            bridge.setObject(service, forKeyedSubscript: NSString(string: "service"))
        }

        // JSContext 的下标 key 要求 NSObjectProtocol，用 NSString 而非 Swift String as NSCopying。
        context.setObject(bridge, forKeyedSubscript: NSString(string: "ish"))
    }

    // MARK: - 受限能力桥接实现

    private static func makeLogFunction(context: JSContext) -> JSValue {
        // 返回 Bool 而非 Void：JSCore 对无返回闭板的签名推断偶有问题，Bool 稳定。
        JSValue(object: { (message: String) -> Bool in
            LogService.shared.debug("[脚本] \(message)", subsystem: "Script")
            return true
        }, in: context)
    }

    private static func makeNowFunction(context: JSContext) -> JSValue {
        JSValue(object: { () -> Double in
            Date().timeIntervalSince1970 * 1000
        }, in: context)
    }

    private static func makeUUIDFunction(context: JSContext) -> JSValue {
        JSValue(object: { () -> String in
            UUID().uuidString
        }, in: context)
    }

    private static func makeBase64EncodeFunction(context: JSContext) -> JSValue {
        JSValue(object: { (text: String) -> String in
            Data(text.utf8).base64EncodedString()
        }, in: context)
    }

    private static func makeBase64DecodeFunction(context: JSContext) -> JSValue {
        JSValue(object: { (encoded: String) -> String in
            guard let data = Data(base64Encoded: encoded) else { return "" }
            return String(data: data, encoding: .utf8) ?? ""
        }, in: context)
    }

    // MARK: - fileSystem 桥接（沙箱目录内）

    /// 把相对路径解析到插件沙箱目录，并阻止越界（../ 与绝对路径）。
    private static func resolveSandboxPath(_ relative: String, config: ScriptBridgeConfig) -> URL? {
        guard let root = config.sandboxDirectory else { return nil }
        let trimmed = relative.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("/"), !trimmed.contains("..") else { return nil }
        return root.appendingPathComponent(trimmed)
    }

    private static func makeFSReadFunction(context: JSContext, config: ScriptBridgeConfig) -> JSValue {
        JSValue(object: { (path: String) -> String in
            guard let url = resolveSandboxPath(path, config: config),
                  let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
            return String(text.prefix(64_000))
        }, in: context)
    }

    private static func makeFSWriteFunction(context: JSContext, config: ScriptBridgeConfig) -> JSValue {
        JSValue(object: { (path: String, text: String) -> Bool in
            guard let url = resolveSandboxPath(path, config: config) else { return false }
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try text.write(to: url, atomically: true, encoding: .utf8)
                return true
            } catch {
                return false
            }
        }, in: context)
    }

    private static func makeFSListFunction(context: JSContext, config: ScriptBridgeConfig) -> JSValue {
        JSValue(object: { () -> String in
            guard let root = config.sandboxDirectory,
                  let files = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return "[]" }
            let payload = files.reduce(into: [String]()) { result, name in
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: root.appendingPathComponent(name).path, isDirectory: &isDir), !isDir.boolValue {
                    result.append(name)
                }
            }
            guard let data = try? JSONSerialization.data(withJSONObject: payload),
                  let json = String(data: data, encoding: .utf8) else { return "[]" }
            return json
        }, in: context)
    }

    // MARK: - network 桥接（白名单域名）

    private static func makeNetRequestFunction(context: JSContext, config: ScriptBridgeConfig, method: String) -> JSValue {
        JSValue(object: { (urlString: String, body: String) -> String in
            guard let url = URL(string: urlString),
                  let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
                  let host = url.host?.lowercased(),
                  config.networkDomains.contains(host) else {
                return ""
            }
            var request = URLRequest(url: url)
            request.httpMethod = method
            request.timeoutInterval = 15
            if method == "POST", !body.isEmpty {
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = body.data(using: .utf8)
            }
            // 脚本线程为后台队列，使用同步请求；超时由 URLRequest 控制。
            let result = URLSession.shared.synchronousData(for: request)
            switch result {
            case .success(let data):
                return String(String(data: data, encoding: .utf8)?.prefix(32_000) ?? "")
            case .failure:
                return ""
            }
        }, in: context)
    }

    // MARK: - clipboard 桥接

    private static func makeClipboardReadFunction(context: JSContext) -> JSValue {
        JSValue(object: { () -> String in
            // UIPasteboard 需主线程访问，用同步切主线程读取。
            var text = ""
            if Thread.isMainThread {
                text = UIPasteboard.general.string ?? ""
            } else {
                DispatchQueue.main.sync { text = UIPasteboard.general.string ?? "" }
            }
            return String(text.prefix(16_000))
        }, in: context)
    }

    // MARK: - share 桥接

    private static func makeShareFunction(context: JSContext) -> JSValue {
        JSValue(object: { (text: String) -> Bool in
            guard !text.isEmpty else { return false }
            DispatchQueue.main.async {
                NotificationCenter.default.post(
                    name: .ishScriptShareRequest,
                    object: nil,
                    userInfo: ["text": text]
                )
            }
            return true
        }, in: context)
    }

    // MARK: - defaults 桥接（独立命名空间）

    private static func defaultsSuite(config: ScriptBridgeConfig) -> UserDefaults? {
        let suffix = config.pluginID.isEmpty ? "unknown" : config.pluginID
        return UserDefaults(suiteName: "ish.plugin.\(suffix)")
    }

    private static func makeDefaultsGetFunction(context: JSContext, config: ScriptBridgeConfig) -> JSValue {
        JSValue(object: { (key: String) -> String in
            defaultsSuite(config: config)?.string(forKey: key) ?? ""
        }, in: context)
    }

    private static func makeDefaultsSetFunction(context: JSContext, config: ScriptBridgeConfig) -> JSValue {
        JSValue(object: { (key: String, value: String) -> Bool in
            guard !key.isEmpty else { return false }
            defaultsSuite(config: config)?.set(value, forKey: key)
            return true
        }, in: context)
    }

    // MARK: - service 桥接

    private static func makeServiceCallFunction(
        context: JSContext,
        handler: @escaping (String, [String: Any]) -> String
    ) -> JSValue {
        JSValue(object: { (name: String, argsJSON: String) -> String in
            let args: [String: Any]
            if let data = argsJSON.data(using: .utf8),
               let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                args = object
            } else {
                args = [:]
            }
            return handler(name, args)
        }, in: context)
    }
}

/// URLSession 同步请求辅助：脚本在后台队列执行，用 semaphore 等待结果。
private extension URLSession {
    enum SyncResult {
        case success(Data)
        case failure(Error)
    }

    func synchronousData(for request: URLRequest) -> SyncResult {
        let semaphore = DispatchSemaphore(value: 0)
        var result: SyncResult = .failure(URLError(.unknown))
        let task = self.dataTask(with: request) { data, _, error in
            if let error {
                result = .failure(error)
            } else if let data {
                result = .success(data)
            }
            semaphore.signal()
        }
        task.resume()
        _ = semaphore.wait(timeout: .now() + request.timeoutInterval + 2)
        task.cancel()
        return result
    }
}

/// 保证 continuation 只 resume 一次：脚本正常完成与超时竞争时，先到者生效。
private final class OnceGate {
    private let lock = NSLock()
    private var resolved = false
    private let continuation: CheckedContinuation<String, Error>

    init(continuation: CheckedContinuation<String, Error>) {
        self.continuation = continuation
    }

    func resolve(_ result: Result<String, Error>) {
        lock.lock()
        defer { lock.unlock() }
        guard !resolved else { return }
        resolved = true
        switch result {
        case .success(let value): continuation.resume(returning: value)
        case .failure(let error): continuation.resume(throwing: error)
        }
    }
}
