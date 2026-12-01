//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation
import Darwin

/// 崩溃捕获：记录未捕获异常与常见 fatal signal 到崩溃日志。
/// 尽力而为的本地诊断，不保证覆盖看门狗 / OOM 杀进程。
/// 两个 handler 均为文件级全局 C 函数，不捕获任何上下文（Swift 对 C 函数指针的硬性要求）。
enum CrashReporter {
    /// 在 App 启动最早时机调用（ISHApp.init）。
    static func install() {
        globalCrashURL = LogService.crashLogURL
        if let path = LogService.crashLogURL?.path {
            globalCrashPathC = path.withCString { strdup($0) }
        }
        NSSetUncaughtExceptionHandler(ishExceptionHandler)
        [SIGABRT, SIGSEGV, SIGBUS, SIGFPE, SIGILL, SIGTRAP].forEach { sig in
            _ = signal(sig, ishSignalHandler)
        }
        LogService.shared.info("崩溃捕获已安装", subsystem: "CrashReporter")
    }
}

/// C handler 使用的全局状态（文件级，非捕获）。
private var globalCrashURL: URL?
private var globalCrashPathC: UnsafeMutablePointer<CChar>?

/// 异常处理器：异常上下文非 signal 上下文，可用 Foundation 拼文本。
private let ishExceptionHandler: @convention(c) (NSException) -> Void = { exception in
    let reason = exception.reason ?? "未知原因"
    let name = exception.name.rawValue
    let stack = exception.callStackSymbols.joined(separator: "\n")
    let block = """
    ===== 未捕获异常 =====
    类型: \(name)
    原因: \(reason)
    堆栈:
    \(stack)
    """
    if let url = globalCrashURL {
        LogService.appendLine(block, to: url)
    }
}

/// signal 处理器：只用 async-signal-safe 的 POSIX 调用。
private let ishSignalHandler: @convention(c) (Int32) -> Void = { sig in
    guard let cPath = globalCrashPathC else { return }
    let fd = open(cPath, O_WRONLY | O_APPEND | O_CREAT, S_IRUSR | S_IWUSR)
    guard fd >= 0 else { return }

    writeCGlobal(fd, "===== 崩溃信号 ")
    writeIntCGlobal(fd, sig)
    writeCGlobal(fd, " =====\n")
    var frames = [UnsafeMutableRawPointer?](repeating: nil, count: 64)
    let count = backtrace(&frames, 64)
    if count > 0 {
        backtrace_symbols_fd(&frames, Int32(count), fd)
    }
    var newline: CChar = 10
    _ = write(fd, &newline, 1)
    close(fd)

    signal(sig, SIG_DFL)
    raise(sig)
}

/// 写静态 C 字符串到 fd（signal-safe）。
private func writeCGlobal(_ fd: Int32, _ text: StaticString) {
    _ = write(fd, text.utf8Start, text.utf8CodeUnitCount)
}

/// 整数转十进制 ASCII 写入 fd（signal-safe，不依赖 Foundation 格式化）。
private func writeIntCGlobal(_ fd: Int32, _ value: Int32) {
    var number = value < 0 ? -value : value
    var digits = [CChar](repeating: 0, count: 12)
    var index = digits.count
    if number == 0 {
        index -= 1
        digits[index] = 48
    }
    while number > 0 {
        index -= 1
        digits[index] = CChar(48 + number % 10)
        number /= 10
    }
    if value < 0 {
        index -= 1
        digits[index] = 45
    }
    let length = digits.count - index
    withUnsafePointer(to: &digits[index]) { ptr in
        _ = write(fd, ptr, length)
    }
}
