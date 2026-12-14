//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.
//
//  ISH Linux 用户态沙箱
//  ------------------------------------------------------------------
//  在 App 沙箱内提供一个真实的 POSIX 用户态环境：
//   - 内核层：WasmKit 的 WASI Preview 1 运行时（MIT 许可）
//   - 工具层：用 wasi-sdk 真实编译的 coreutils（ishcore.wasm，C 源码，
//     通过标准 POSIX/wasi-libc API 访问文件系统，不是 Swift 伪造的命令）
//   - 文件系统：App 沙箱内的专属目录，preopen 为 Linux 根目录 /
//
//  技术边界（诚实说明）：WASI 没有 fork/exec/多进程概念，因此不支持真正的
//  shell 管道、后台任务或任意 Linux 二进制。这里提供的是"真实编译的 POSIX
//  工具 + 真实 WASI syscall + 持久化虚拟文件系统"，足以让 AI 完成文件读写、
//  目录操作、文本处理等任务，但不是完整 Linux 内核。

import Foundation
import WasmKit
import WasmKitWASI
import SystemPackage

// MARK: - 沙箱错误

enum LinuxSandboxError: LocalizedError {
    case sandboxUnavailable
    case rootSetupFailed(String)
    case wasmNotFound
    case moduleLoadFailed(String)
    case instantiateFailed(String)
    case executionFailed(String)
    case timeout
    case commandRejected(String)

    var errorDescription: String? {
        switch self {
        case .sandboxUnavailable: return "Linux 沙箱在当前设备不可用。"
        case .rootSetupFailed(let d): return "Linux 根目录初始化失败：\(d)"
        case .wasmNotFound: return "找不到 coreutils 运行时（ishcore.wasm）。"
        case .moduleLoadFailed(let d): return "加载 coreutils 失败：\(d)"
        case .instantiateFailed(let d): return "实例化 Linux 命令失败：\(d)"
        case .executionFailed(let d): return "命令执行失败：\(d)"
        case .timeout: return "命令执行超时。"
        case .commandRejected(let d): return "命令被拒绝：\(d)"
        }
    }
}

// MARK: - 命令执行结果

struct LinuxCommandResult: Sendable {
    let command: String
    let stdout: String
    let stderr: String
    let exitCode: UInt32
    var succeeded: Bool { exitCode == 0 }

    /// 供模型阅读的合并输出（带退出码）。
    var modelText: String {
        var parts: [String] = []
        if !stdout.isEmpty { parts.append(stdout) }
        if !stderr.isEmpty { parts.append("[stderr] \(stderr)") }
        if exitCode != 0 { parts.append("[exit \(exitCode)]") }
        return parts.joined(separator: "\n").prefix(16_000).description
    }
}

// MARK: - 权限策略

enum LinuxSandboxPermission: String, Codable, Sendable {
    case readOnlyAuto = "readonly_auto"       // 只读命令自动执行
    case confirmWrites = "confirm_writes"     // 写操作需用户确认（默认）
    case confirmAll = "confirm_all"           // 每条命令都需确认
}

/// 命令风险等级。用于权限控制。
enum LinuxCommandRisk: Sendable {
    case read        // echo/pwd/ls/cat/wc/head/date/env/uname/help
    case write       // mkdir/touch/rm
}

// MARK: - 主服务

/// ISH Linux 用户态沙箱。线程安全，可在任意 async 上下文调用。
final class LinuxSandboxService {

    static let shared = LinuxSandboxService()

    /// 虚拟 Linux 根目录在 App 沙箱中的物理位置。
    private var rootURL: URL?
    private let wasmData: Data?

    /// 命令白名单与风险分级（仅允许真实编译进 ishcore.wasm 的命令）。
    private static let commandRisk: [String: LinuxCommandRisk] = [
        "echo": .read, "pwd": .read, "ls": .read, "cat": .read,
        "wc": .read, "head": .read, "date": .read, "env": .read,
        "uname": .read, "help": .read,
        "mkdir": .write, "touch": .write, "rm": .write
    ]

    /// 当前权限策略（持久化在 UserDefaults）。默认只读。
    var permission: LinuxSandboxPermission {
        get {
            let raw = UserDefaults.standard.string(forKey: "ish.linux.permission")
            return LinuxSandboxPermission(rawValue: raw ?? "") ?? .readOnlyAuto
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "ish.linux.permission") }
    }

    /// 是否已授权写模式（用户在设置页开启）。默认关闭。
    var writeModeEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: "ish.linux.writeMode") }
        set { UserDefaults.standard.set(newValue, forKey: "ish.linux.writeMode") }
    }

    /// 沙箱总开关。
    var isEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: "ish.linux.enabled") == nil { return true }
            return UserDefaults.standard.bool(forKey: "ish.linux.enabled")
        }
        set { UserDefaults.standard.set(newValue, forKey: "ish.linux.enabled") }
    }

    private init() {
        // 从 App bundle 加载真实编译的 coreutils wasm。
        var loaded: Data?
        if let url = Bundle.main.url(forResource: "ishcore", withExtension: "wasm") {
            loaded = try? Data(contentsOf: url)
        }
        #if DEBUG
        // 开发预览兜底：从源码资源目录读取（SwiftPM 可执行目标下 Bundle.main 可能不含资源）。
        if loaded == nil {
            let candidates = [
                FileManager.default.currentDirectoryPath + "/Sources/ISHApp/Resources/ishcore.wasm",
                "/workspace/ios-harness/Sources/ISHApp/Resources/ishcore.wasm"
            ]
            for path in candidates where FileManager.default.fileExists(atPath: path) {
                loaded = try? Data(contentsOf: URL(fileURLWithPath: path))
                if loaded != nil { break }
            }
        }
        #endif
        self.wasmData = loaded
        setupRoot()
    }

    // MARK: - 虚拟根目录

    /// 初始化 Linux 根目录（在 App Documents 下的隐藏目录）。
    private func setupRoot() {
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            LogService.shared.error("无法定位 Documents 目录", subsystem: "Linux")
            return
        }
        let root = docs.appendingPathComponent(".ish-linux", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            // 初始化几个典型 Linux 目录，营造真实用户态环境。
            for dir in ["bin", "etc", "home", "tmp", "usr"] {
                let sub = root.appendingPathComponent(dir, isDirectory: true)
                try? FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
            }
            // 默认 motd。
            let motd = root.appendingPathComponent("etc/motd")
            if !FileManager.default.fileExists(atPath: motd.path) {
                try? "ISH Linux userland (WASI preview1)\n".write(to: motd, atomically: true, encoding: .utf8)
            }
            self.rootURL = root
            LogService.shared.info("Linux 根目录就绪：\(root.lastPathComponent)", subsystem: "Linux")
        } catch {
            LogService.shared.error("Linux 根目录创建失败：\(error.localizedDescription)", subsystem: "Linux")
        }
    }

    /// 虚拟根目录的物理路径（供设置页展示与文件管理用）。
    var rootPath: String { rootURL?.path ?? "" }

    /// 列出根目录下的文件（供设置页浏览）。
    func listRoot(relativePath: String = "/") -> [String] {
        guard let root = rootURL else { return [] }
        let safe = sanitizeRelative(relativePath)
        let dir = root.appendingPathComponent(safe, isDirectory: true)
        return (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
    }

    // MARK: - 命令执行

    /// 执行一条 Linux 命令。命令格式为 "命令名 参数..."，仅支持白名单命令。
    /// - Parameter command: 完整命令行，例如 "ls -la /" 或 "echo hello"。
    /// - Parameter approved: 写操作命令的用户授权（权限策略为 confirmWrites/confirmAll 时需要）。
    @discardableResult
    func execute(command: String, approved: Bool = false) async throws -> LinuxCommandResult {
        guard isEnabled else {
            throw LinuxSandboxError.commandRejected("Linux 沙箱已在设置中关闭。")
        }
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return LinuxCommandResult(command: trimmed, stdout: "", stderr: "", exitCode: 0)
        }

        // 拆分命令（简单空格切分，不支持引号；白名单命令参数足够用）。
        let tokens = trimmed.split(separator: " ").map(String.init)
        let cmd = tokens[0]
        guard let risk = Self.commandRisk[cmd] else {
            throw LinuxSandboxError.commandRejected("未知命令 \(cmd)。可用：\(Self.commandRisk.keys.sorted().joined(separator: " "))")
        }

        // 权限检查。
        // 默认只读：AI 只能执行只读命令，写操作必须用户在设置页开启「读写模式」授权。
        // 终端视图手动执行时传 approved=true，视为用户已确认。
        switch permission {
        case .confirmAll:
            if !approved { throw LinuxSandboxError.commandRejected("需要用户确认后才能执行。") }
        case .confirmWrites:
            // 用户在设置页开启读写模式即视为已授权写操作。
            if risk == .write && !approved && !writeModeEnabled {
                throw LinuxSandboxError.commandRejected("写操作需要用户确认后执行。请在设置中开启 Linux 读写模式。")
            }
        case .readOnlyAuto:
            if risk == .write && !approved {
                throw LinuxSandboxError.commandRejected("当前为只读模式，禁止写操作。请在设置中开启 Linux 读写模式。")
            }
        }

        guard let wasm = wasmData else { throw LinuxSandboxError.wasmNotFound }
        guard let root = rootURL else { throw LinuxSandboxError.rootSetupFailed("根目录未就绪") }

        LogService.shared.info("执行 Linux 命令：\(cmd)（风险=\(risk == .read ? "读" : "写")）", subsystem: "Linux")

        // 在后台队列同步执行（WasmKit 同步 API）。
        let result = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let r = try Self.runWasm(
                        wasm: wasm,
                        root: root,
                        args: tokens,
                        stdinData: nil
                    )
                    continuation.resume(returning: r)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
        return result
    }

    // MARK: - WasmKit WASI 执行核心

    /// 用 WasmKit 的 WASI 运行时执行真实编译的 coreutils wasm。
    /// 通过 pipe 捕获 stdout/stderr，preopen 虚拟根目录为 /。
    private static func runWasm(
        wasm: Data,
        root: URL,
        args: [String],
        stdinData: Data?
    ) throws -> LinuxCommandResult {
        // 创建输出捕获管道。
        var outPipe = [Int32](repeating: 0, count: 2)
        var errPipe = [Int32](repeating: 0, count: 2)
        guard pipe(&outPipe) == 0, pipe(&errPipe) == 0 else {
            throw LinuxSandboxError.executionFailed("无法创建输出管道")
        }
        defer {
            close(outPipe[0]); close(outPipe[1])
            close(errPipe[0]); close(errPipe[1])
        }

        let stdoutFD = FileDescriptor(rawValue: outPipe[1])
        let stderrFD = FileDescriptor(rawValue: errPipe[1])
        let stdinFD = FileDescriptor.standardInput

        do {
            let wasi = try WASIBridgeToHost(
                args: args,
                environment: [
                    "PATH": "/bin:/usr/bin",
                    "HOME": "/home",
                    "USER": "ish",
                    "TERM": "xterm"
                ],
                preopens: ["/": root.path],
                stdin: stdinFD,
                stdout: stdoutFD,
                stderr: stderrFD
            )

            let engine = Engine()
            let store = Store(engine: engine)
            var imports = Imports()
            wasi.link(to: &imports, store: store)

            let module = try parseWasm(bytes: Array(wasm))
            let instance = try module.instantiate(store: store, imports: imports)
            let exitCode = try wasi.start(instance)

            // 关闭写端后读取管道全部内容。
            close(outPipe[1]); outPipe[1] = -1
            close(errPipe[1]); errPipe[1] = -1

            let outData = readAll(fd: outPipe[0])
            let errData = readAll(fd: errPipe[0])
            let stdout = String(decoding: outData, as: UTF8.self)
            let stderr = String(decoding: errData, as: UTF8.self)

            return LinuxCommandResult(
                command: args.joined(separator: " "),
                stdout: stdout,
                stderr: stderr,
                exitCode: exitCode
            )
        } catch let e as LinuxSandboxError {
            throw e
        } catch {
            throw LinuxSandboxError.executionFailed(String(describing: error))
        }
    }

    /// 从文件描述符读取全部可用字节直到 EOF。
    private static func readAll(fd: Int32) -> Data {
        var result = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        let chunkSize = buf.count // 在 withUnsafeMutableBytes 外捕获，避免独占访问冲突
        while true {
            let n = buf.withUnsafeMutableBytes { raw -> Int in
                #if os(Linux)
                return Glibc.read(fd, raw.baseAddress, chunkSize)
                #else
                return Darwin.read(fd, raw.baseAddress, chunkSize)
                #endif
            }
            if n <= 0 { break }
            result.append(contentsOf: buf[0..<n])
            if result.count > 1_000_000 { break } // 输出上限 1MB
        }
        return result
    }

    /// 把用户路径规范为沙箱内的相对路径，阻止 `..` 逃逸。
    private func sanitizeRelative(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let components = trimmed.split(separator: "/").filter { $0 != ".." && $0 != "." }
        return components.joined(separator: "/")
    }
}

// MARK: - 平台 import

#if os(Linux)
import Glibc
#else
import Darwin
#endif
