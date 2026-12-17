//
//  ISHBridge.h
//  ios-harness (ISH)
//
//  iSH ARM64 内嵌 Linux 引擎的 Objective-C 桥接层。
//  本层把 iSH 内核（GPLv3，来自 OpenMinis/ish-arm64）封装成一组纯粹的
//  Foundation 接口，供 SwiftUI 主 App 调用。它刻意不依赖 iSH 原 App 的
//  UIKit / WKWebView / Roots / security-scoped bookmark 等组件，只做两件事：
//    1) 用指定 rootfs 目录引导（boot）内核；
//    2) 在 guest Linux 里执行 /bin/sh -c <command>，把输出逐行回调给 Swift。
//
//  因此 AI 可以在一个真实的、可 apk 装包的 Alpine Linux 环境里操作文件、
//  运行 Python/Node/NPM 等，而宿主 App 保持纯 SwiftUI 架构。
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 单次命令执行结果。
@interface ISHCommandResult : NSObject

/// guest 进程退出码（0 表示成功）。
@property (nonatomic, readonly) int exitCode;
/// guest 进程 PID。
@property (nonatomic, readonly) int pid;
/// 标准输出（已按行拼接，保留换行）。
@property (nonatomic, readonly, copy) NSString *output;
/// 标准错误（已按行拼接，保留换行）。
@property (nonatomic, readonly, copy) NSString *errorOutput;
/// 执行耗时（秒）。
@property (nonatomic, readonly) NSTimeInterval duration;
/// 是否超时或被取消。
@property (nonatomic, readonly) BOOL timedOut;

@end

/// 逐行输出回调。line 为单行文本（不含换行）；isStdErr 区分来源。
typedef void (^ISHLineCallback)(NSString *line, BOOL isStdErr);
/// 命令完成回调，保证在主队列执行。
typedef void (^ISHCommandCompletion)(ISHCommandResult *result);

@interface ISHBridge : NSObject

/// 内核是否已成功引导。
+ (BOOL)isBooted;

/// 用 fakefs rootfs 目录引导内核（幂等，重复调用只 boot 一次）。
/// @param rootFSPath fakefs 根目录（其中包含 data/ 子目录与 meta.db）。
/// @return 0 成功；负数或内核错误码表示失败。
+ (int)bootWithRootFSPath:(NSString *)rootFSPath
    NS_SWIFT_NAME(boot(withRootFSPath:));

/// 把宿主沙箱里的一个目录 bind mount 到 guest 的某个路径（需先 boot）。
/// @param guestPath guest 内路径，如 @"/mnt/work"。
/// @param hostPath 宿主绝对路径（App 沙箱内）。
/// @param readOnly 是否只读。
+ (int)bindMountGuestPath:(NSString *)guestPath hostPath:(NSString *)hostPath readOnly:(BOOL)readOnly
    NS_SWIFT_NAME(bindMount(guestPath:hostPath:readOnly:));

/// 取消 bind mount。
+ (int)unmountGuestPath:(NSString *)guestPath;

/// 执行 `/bin/sh -c <command>`，异步，输出逐行回调，完成回调在主队列。
/// @return guest PID（>0）或负数错误码。
+ (int)executeCommand:(NSString *)command
         lineCallback:(nullable ISHLineCallback)lineCallback
           completion:(nullable ISHCommandCompletion)completion
    NS_SWIFT_NAME(executeCommand(_:lineCallback:completion:));

/// 同步执行并最多等待 timeout 秒（0 表示不等待）。返回 nil 表示启动失败。
+ (nullable ISHCommandResult *)executeCommandSync:(NSString *)command timeout:(NSTimeInterval)timeout
    NS_SWIFT_NAME(executeCommandSync(_:timeout:));

/// 向 guest 进程发信号。
+ (BOOL)killProcess:(int)pid signal:(int)signal;

/// 内核/引擎版本串（用于设置页展示）。
+ (NSString *)engineVersion NS_SWIFT_NAME(engineVersion());

@end

NS_ASSUME_NONNULL_END
