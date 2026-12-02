//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation
import JavaScriptCore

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
    static func execute(code: String, args: [String: Any], timeout: TimeInterval) async throws -> String {
        guard !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ScriptExecutionError.emptyCode
        }
        let clampedTimeout = min(max(timeout, 1), 60)

        return try await withCheckedThrowingContinuation { continuation in
            let gate = OnceGate(continuation: continuation)
            let queue = DispatchQueue(label: "ish.script.execute", qos: .userInitiated)
            let work = DispatchWorkItem {
                do {
                    let result = try runScript(code: code, args: args)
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

    private static func runScript(code: String, args: [String: Any]) throws -> String {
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

        installBridge(in: context)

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

    /// 只注入纯函数，不暴露任何原生对象 / 网络 / 文件能力。
    private static func installBridge(in context: JSContext?) {
        guard let context else { return }

        let bridge = JSValue(newObjectIn: context)!
        bridge.setObject(makeLogFunction(context: context), forKeyedSubscript: NSString(string: "log"))
        bridge.setObject(makeNowFunction(context: context), forKeyedSubscript: NSString(string: "now"))
        bridge.setObject(makeUUIDFunction(context: context), forKeyedSubscript: NSString(string: "uuid"))
        bridge.setObject(makeBase64EncodeFunction(context: context), forKeyedSubscript: NSString(string: "base64Encode"))
        bridge.setObject(makeBase64DecodeFunction(context: context), forKeyedSubscript: NSString(string: "base64Decode"))
        // JSContext 的下标 key 要求 NSObjectProtocol，用 NSString 而非 Swift String as NSCopying。
        context.setObject(bridge, forKeyedSubscript: NSString(string: "ish"))
    }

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
