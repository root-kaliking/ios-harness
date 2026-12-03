//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation
import WasmKit

/// WASM 工具执行引擎（P5）：用 WasmKit 在设备本地运行 WebAssembly 模块。
///
/// 调用约定（ISH WASM ABI，插件作者需遵循）：
/// - 模块导出内存 `memory`。
/// - 模块导出函数（默认名 `run`，可用 wasmExportName 改），签名 (ptr:i32, len:i32) -> i64：
///   ptr/len 指向输入 JSON 在内存中的位置；返回的 i64 高 32 位为结果指针、低 32 位为结果长度。
/// - 若模块导出 `allocate(size:i32)->i32`，宿主优先用它分配输入缓冲区；否则写入 offset 0。
///
/// 沙箱：WASM 线性内存天然隔离，宿主仅注入日志桥接（可选），无任何文件/网络能力。
/// 超时：WasmKit 无法中断同步执行，采用与 JSCore 相同的 continuation + 超时返回策略。
enum WasmExecutor {

    enum WasmError: LocalizedError {
        case invalidBase64
        case parseFailed(String)
        case instantiateFailed(String)
        case noMemory
        case noExport(String)
        case trap(String)
        case timeout
        case invalidResult

        var errorDescription: String? {
            switch self {
            case .invalidBase64: return "WASM 模块 base64 解码失败。"
            case .parseFailed(let d): return "WASM 模块解析失败：\(d)"
            case .instantiateFailed(let d): return "WASM 模块实例化失败：\(d)"
            case .noMemory: return "WASM 模块未导出名为 memory 的内存。"
            case .noExport(let name): return "WASM 模块未导出函数 \(name)。"
            case .trap(let d): return "WASM 执行陷入陷阱：\(d)"
            case .timeout: return "WASM 执行超时，已停止等待。"
            case .invalidResult: return "WASM 返回结果无法读取。"
            }
        }
    }

    /// 执行一个 WASM 工具。线程安全，可在任意 async 上下文 await。
    static func execute(
        wasmBase64: String,
        exportName: String,
        arguments: [String: Any],
        timeout: TimeInterval,
        logHandler: ((String) -> Void)? = nil
    ) async throws -> String {
        guard let bytes = Data(base64Encoded: wasmBase64.trimmingCharacters(in: .whitespacesAndNewlines)),
              !bytes.isEmpty else {
            throw WasmError.invalidBase64
        }
        let clamped = min(max(timeout, 1), 60)

        return try await withCheckedThrowingContinuation { continuation in
            let gate = OnceGate(continuation: continuation)
            let queue = DispatchQueue(label: "ish.wasm.execute", qos: .userInitiated)
            queue.async {
                do {
                    let result = try runModule(
                        bytes: bytes,
                        exportName: exportName,
                        arguments: arguments,
                        logHandler: logHandler
                    )
                    gate.resolve(.success(result))
                } catch {
                    gate.resolve(.failure(error))
                }
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + clamped) {
                gate.resolve(.failure(WasmError.timeout))
            }
        }
    }

    // MARK: - 同步执行

    private static func runModule(
        bytes: Data,
        exportName: String,
        arguments: [String: Any],
        logHandler: ((String) -> Void)?
    ) throws -> String {
        let engine = Engine()
        let store = Store(engine: engine)

        // 宿主日志桥接（可选）：模块可 import env.log(ptr:i32,len:i32)。
        let imports: Imports
        if let logHandler {
            let logFn = Function(store: store, parameters: [.i32, .i32], results: []) { caller, args in
                let ptr = Int(UInt32(args[0].i32))
                let len = Int(UInt32(args[1].i32))
                if let memory = caller.instance?.exports[memory: "memory"],
                   ptr >= 0, len >= 0, ptr + len <= memory.data.count {
                    let text = String(decoding: memory.data[ptr..<(ptr + len)], as: UTF8.self)
                    logHandler(text)
                }
                return []
            }
            imports = ["env": ["log": logFn]]
        } else {
            imports = [:]
        }

        let module: Module
        do {
            module = try parseWasm(bytes: Array(bytes))
        } catch {
            throw WasmError.parseFailed(String(describing: error))
        }

        let instance: Instance
        do {
            instance = try module.instantiate(store: store, imports: imports)
        } catch {
            throw WasmError.instantiateFailed(String(describing: error))
        }

        guard let memory = instance.exports[memory: "memory"] else {
            throw WasmError.noMemory
        }
        guard let runFunction = instance.exports[function: exportName] else {
            throw WasmError.noExport(exportName)
        }

        // 序列化参数 JSON。
        let inputData = (try? JSONSerialization.data(withJSONObject: arguments)) ?? Data("{}".utf8)

        // 分配输入缓冲区：优先用模块导出的 allocate，否则写 offset 0。
        let inputPtr: Int
        if let allocate = instance.exports[function: "allocate"] {
            let results = try allocate.invoke([.i32(UInt32(inputData.count))])
            guard let first = results.first else { throw WasmError.invalidResult }
            inputPtr = Int(UInt32(first.i32))
        } else {
            inputPtr = 0
        }

        // 把输入字节写入内存。
        guard inputPtr >= 0, inputPtr + inputData.count <= memory.data.count else {
            throw WasmError.invalidResult
        }
        memory.withUnsafeMutableBufferPointer(offset: UInt(inputPtr), count: inputData.count) { buffer in
            inputData.withUnsafeBytes { src in
                if let base = src.baseAddress, let dst = buffer.baseAddress {
                    dst.copyMemory(from: base, byteCount: inputData.count)
                }
            }
        }

        // 调用导出函数：run(ptr:i32, len:i32) -> i64（高32位结果指针 / 低32位长度）。
        let results = try runFunction.invoke([
            .i32(UInt32(truncatingIfNeeded: inputPtr)),
            .i32(UInt32(truncatingIfNeeded: inputData.count))
        ])
        guard let result = results.first else { return "" }

        let packed = result.i64
        let resultPtr = Int(UInt32(truncatingIfNeeded: packed >> 32))
        let resultLen = Int(UInt32(truncatingIfNeeded: packed & 0xffff_ffff))
        guard resultPtr >= 0, resultLen >= 0, resultPtr + resultLen <= memory.data.count else {
            throw WasmError.invalidResult
        }
        let output = String(decoding: memory.data[resultPtr..<(resultPtr + resultLen)], as: UTF8.self)
        return String(output.prefix(16_000))
    }
}
