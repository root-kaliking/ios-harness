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
/// iOS 上 `com.apple.security.cs.allow-jit` entitlement 永不授予；JavaScriptCore 能否 JIT
/// 只取决于进程是否处于被调试状态（`CS_DEBUGGED` / `P_TRACED`）。StikDebug 等工具附加
/// 调试器后该标志置位，JSCore 才会编译 JIT；否则自动降级解释器（功能不受影响，仅较慢）。
///
/// App 无法自行开启 JIT（需要外部调试器附加），只能用公开 API `sysctl` 读取自身
/// `P_TRACED` 标志做真实检测，据此展示状态并引导用户用 StikDebug 操作。
enum JITRuntimeStatus: Equatable {
    /// 进程正被调试器附加 → JSCore 处于 JIT 模式。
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
            return "进程已被调试器附加，JavaScriptCore 以 JIT 模式运行，计算密集型插件脚本执行更快。"
        case .interpreter:
            return "当前未检测到调试器附加，JavaScriptCore 以解释模式运行。脚本功能完整，仅大数据量计算较慢。"
        }
    }
}

/// JIT 运行时检测服务：用公开 `sysctl(KERN_PROC_PID)` 读取自身 `P_TRACED` 标志。
///
/// 这是 Apple 公开 API（非私有 symbol），不依赖越狱，Tailored for 侧载分发。
/// 调试器（StikDebug / debugserver）附加后该位置位，与 JSCore JIT 可用性强相关。
enum JITDetectionService {
    /// 当前 JIT 运行时状态。检测失败按「解释器」处理（保守，不虚报 JIT）。
    static func currentStatus() -> JITRuntimeStatus {
        isBeingDebugged ? .jitActive : .interpreter
    }

    /// 进程是否被调试器跟踪（P_TRACED 标志）。
    private static var isBeingDebugged: Bool {
        var info = kinfo_proc()
        var size = size_t(MemoryLayout<kinfo_proc>.stride)
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        let result = sysctl(&mib, u_int(mib.count), &info, &size, nil, 0)
        guard result == 0 else { return false }
        return (info.kp_proc.p_flag & Int32(P_TRACED)) != 0
    }
}
