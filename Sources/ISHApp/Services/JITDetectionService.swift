//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// JIT 运行时状态。
///
/// 依据 LiveContainer 官方实现（`LCBootstrap.m` / `checkJITEnabled`）：进程是否处于
/// 被调试状态由 codesign flag `CS_DEBUGGED`(0x10000000) 判定——这也是官方判断 JIT
/// 是否可用的标准。StikDebug 等 JIT enabler 附加调试器后该位置位，JavaScriptCore
/// 才可能启用 JIT；否则自动降级解释器（功能完整，仅较慢）。
///
/// iOS 26+（A15+/M2+）还需在 LiveContainer 中为 ISH 选择 JIT launch Script
/// （官方内置的 `universal.js`）。详见 JITGuideView。
enum JITRuntimeStatus: Equatable {
    /// 进程正被调试器附加（CS_DEBUGGED 置位）→ JSCore 具备 JIT 条件。
    case jitActive
    /// 未被调试，或检测失败 → JSCore 走解释器（功能完整，仅慢）。
    case interpreter

    var title: String {
        switch self {
        case .jitActive: return "JIT 已启用"
        case .interpreter: return "解释器模式"
        }
    }

    var symbol: String {
        switch self {
        case .jitActive: return "bolt.fill"
        case .interpreter: return "tortoise.fill"
        }
    }

    var detail: String {
        switch self {
        case .jitActive:
            return "进程已被调试器附加（CS_DEBUGGED），JavaScriptCore 具备 JIT 条件，计算密集型插件脚本执行更快。若脚本仍偏慢，请确认已在 LiveContainer 为 ISH 选择 JIT 脚本（universal.js）。"
        case .interpreter:
            return "当前未检测到调试器附加，JavaScriptCore 以解释模式运行。脚本功能完整，仅大数据量计算较慢。可在 LiveContainer 中开启 JIT 后点「重新检测」。"
        }
    }
}

/// JIT 运行时检测服务。
///
/// 主路径与 LiveContainer 官方一致：用 `csops(getpid(), 0, ...)` 读 codesign flags，
/// 判断 `CS_DEBUGGED`。回退路径用公开 `sysctl(KERN_PROC_PID)` 读 `P_TRACED`。
/// 均为公开系统 API（非私有 symbol），不依赖越狱，适配侧载分发。
/// `csops` 未由 Swift Darwin module 导出，用 @_silgen_name 直接绑定 libsystem 的 C 符号。
/// 签名：`int csops(pid_t pid, unsigned int ops, void *attributes, size_t attributes_size)`。
#if canImport(Darwin)
@_silgen_name("csops")
private func ish_csops(_ pid: Int32, _ ops: UInt32, _ attributes: UnsafeMutableRawPointer?, _ attributesSize: Int32) -> Int32
#endif

enum JITDetectionService {
    /// CS_DEBUGGED：进程被调试器附加的 codesign 标志位（与 LiveContainer 官方一致）。
    private static let csDebugged: Int32 = 0x1000_0000

    /// 当前 JIT 运行时状态。检测失败按「解释器」处理（保守，不虚报 JIT）。
    static func currentStatus() -> JITRuntimeStatus {
        isBeingDebugged ? .jitActive : .interpreter
    }

    /// 进程是否被调试器附加。
    private static var isBeingDebugged: Bool {
        #if canImport(Darwin)
        // 主路径：官方 LiveContainer 采用的 csops + CS_DEBUGGED。
        var flags: Int32 = 0
        let csResult = withUnsafeMutablePointer(to: &flags) { ptr -> Int32 in
            ptr.withMemoryRebound(to: UInt8.self, capacity: MemoryLayout<Int32>.size) { bytes in
                ish_csops(getpid(), 0, UnsafeMutableRawPointer(bytes), Int32(MemoryLayout<Int32>.size))
            }
        }
        if csResult == 0 {
            return (flags & csDebugged) != 0
        }
        #endif

        // 回退路径：公开 sysctl 读取 P_TRACED（同为"被调试"标志）。
        var info = kinfo_proc()
        var size = size_t(MemoryLayout<kinfo_proc>.stride)
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        let result = sysctl(&mib, u_int(mib.count), &info, &size, nil, 0)
        guard result == 0 else { return false }
        return (info.kp_proc.p_flag & Int32(P_TRACED)) != 0
    }
}
