//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation
import Darwin

/// 崩溃捕获：记录未捕获的 Objective-C/Swift 异常与常见 fatal signal 到崩溃日志。
/// 捕获是「尽力而为」的本地诊断，不保证覆盖所有崩溃类型（如主线程看门狗、OOM 杀进程）。
/// signal 处理器内只调用 async-signal-safe 的 POSIX 函数，避免二次崩溃。
enum CrashReporter {
    /// 在 App 启动最早时机调用（ISHApp.init）。
    static func install() {
        installExceptionHandler()
        installSignalHandlers()
        LogService.shared.info("崩溃捕获已安装", subsystem: "CrashReporter")
    }

    // MARK: - 异常捕获

    private static func installExceptionHandler() {
        NSSetUncaughtExceptionHandler { exception in
            let reason = exception.reason ?? "未知原因"
            let name = exception.name.rawValue
            let stack = exception.callStackSymbols.joined(separator: "\n")
            let block = """
            ===== 未捕获异常 \(timestampText()) =====
            类型: \(name)
            原因: \(reason)
            堆栈:
            \(stack)

            """
            appendCrash(block)
        }
    }

    // MARK: - Signal 捕获

    /// 全局 C 函数指针：signal 处理器不能捕获上下文，只能读全局静态路径。
    private static let signalHandler: @convention(c) (Int32) -> Void = { sig in
        guard let cPath = crashPathC else { return }
        let fd = open(cPath, O_WRONLY | O_APPEND | O_CREAT, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { return }

        var buffer = [CChar](repeating: 0, count: 256)
        buffer.withUnsafeMutableBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            _ = snprintf(base, buf.count,
                         "===== 崩溃信号 %d %lld =====\n", sig, Int64(time(nil)))
            _ = write(fd, base, strlen(base))
        }
        // backtrace_symbols_fd 是 async-signal-safe 的（直接写 fd），可保留地址堆栈
        var frames = [UnsafeMutableRawPointer?](repeating: nil, count: 64)
        let count = backtrace(&frames, 64)
        if count > 0 {
            backtrace_symbols_fd(&frames, Int32(count), fd)
        }
        var newline: CChar = 10
        _ = write(fd, &newline, 1)
        close(fd)

        // 恢复默认处理并重新抛信号，让系统正常终止进程
        signal(sig, SIG_DFL)
        raise(sig)
    }

    private static func installSignalHandlers() {
        if let path = LogService.crashLogURL?.path {
            crashPathC = path.withCString { strdup($0) }
        }
        [SIGABRT, SIGSEGV, SIGBUS, SIGFPE, SIGILL, SIGTRAP].forEach { sig in
            _ = signal(sig, signalHandler)
        }
    }

    // MARK: - 辅助

    /// signal 处理器使用的 C 字符串路径（进程生命周期内不释放）。
    private static var crashPathC: UnsafeMutablePointer<CChar>?

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static func timestampText() -> String {
        isoFormatter.string(from: Date())
    }

    /// 从普通代码路径追加崩溃文本（异常处理器中调用，非 signal 上下文）。
    private static func appendCrash(_ text: String) {
        LogService.appendLine(text.trimmingCharacters(in: .newlines), to: LogService.crashLogURL)
        LogService.shared.error("捕获到未捕获异常", subsystem: "CrashReporter")
    }
}
