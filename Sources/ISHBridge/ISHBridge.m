//
//  ISHBridge.m
//  ios-harness (ISH)
//
//  iSH ARM64 内核桥接实现（GPLv3）。
//  boot 流程裁剪自 deps/ish/app/AppDelegate.m 的 -boot，去掉了所有 UIKit /
//  WKWebView / Roots / iosfs / 动态设备（剪贴板/定位）/ DNS 依赖，只保留让
//  guest Linux 可运行所必需的内核初始化。
//  执行器裁剪自 deps/ish/app/ISHShellExecutor.m，改为自包含：用宿主 pipe +
//  realfs_fdops adhoc fd 接管 guest 的 stdin/stdout/stderr，逐行回调；进程退出
//  通知不再依赖 AppDelegate 的 ProcessExitedNotification，而是本文件内部注册
//  exit_hook 直接分发，避免与原 App 层耦合。
//

#import "ISHBridge.h"

// iSH 的 fs/fake.h 等内部头要求定义 ISH_INTERNAL 才能引入（bind mount API 在
// 其中声明）。桥接层作为内核的宿主集成方，视为内部使用者。
#ifndef ISH_INTERNAL
#define ISH_INTERNAL 1
#endif

// iSH 内核 C 接口。头文件由 scripts/build_ish_ios.sh 导出到
// deps/build-out/include/ish/，构建时 HEADER_SEARCH_PATHS 指向该目录。
#include "kernel/init.h"
#include "kernel/calls.h"
#include "kernel/task.h"
#include "kernel/signal.h"
#include "kernel/fs.h"          // fakefs / procfs / devptsfs / do_mount / adhoc_fd_create
#include "debug.h"              // die_handler
#include "fs/dev.h"
#include "fs/devices.h"
#include "fs/fd.h"
#include "fs/real.h"
#include "fs/path.h"
#include "fs/fake.h"
#include "fs/tty.h"
#include "util/sync.h"          // lock / unlock

#include <errno.h>
#include <fcntl.h>
#include <string.h>
#include <unistd.h>
#include <sys/stat.h>

static NSString *const kISHBridgeExitNotification = @"ISHBridgeProcessDidExitNotification";

#pragma mark - 内核退出/崩溃钩子

// guest 进程退出时由内核在 pids_lock 下回调。转发到主线程通知。
static void ish_bridge_handle_exit(struct task *task, int code) {
    // 与 iSH 原实现一致：只关心 init 及其直接子进程，过滤深层后代。
    if (task->parent != NULL && task->parent->parent != NULL)
        return;
    pid_t pid = task->pid;
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:kISHBridgeExitNotification
                                                            object:nil
                                                          userInfo:@{@"pid": @(pid), @"code": @(code)}];
    });
}

// 内核 panic/die。仅记录，避免抛异常导致 App 崩溃。
static void ish_bridge_handle_die(const char *msg) {
    NSLog(@"[ISHBridge] kernel die: %s", msg ? msg : "(null)");
}

#pragma mark - 结果对象（内部可写）

@interface ISHCommandResult ()
@property (nonatomic, readwrite) int exitCode;
@property (nonatomic, readwrite) int pid;
@property (nonatomic, readwrite, copy) NSString *output;
@property (nonatomic, readwrite, copy) NSString *errorOutput;
@property (nonatomic, readwrite) NSTimeInterval duration;
@property (nonatomic, readwrite) BOOL timedOut;
@end

@implementation ISHCommandResult
- (NSString *)output { return _output ? _output : @""; }
- (NSString *)errorOutput { return _errorOutput ? _errorOutput : @""; }
@end

#pragma mark - 执行上下文

@interface ISHCommandContext : NSObject
@property (nonatomic) int guestPid;
@property (nonatomic, strong) NSDate *startTime;
@property (nonatomic, copy) ISHLineCallback lineCallback;
@property (nonatomic, copy) ISHCommandCompletion completion;
@property (nonatomic, strong) NSMutableString *stdoutBuffer;
@property (nonatomic, strong) NSMutableString *stderrBuffer;
@property (nonatomic) dispatch_semaphore_t waitSemaphore;
@property (nonatomic) BOOL isCompleted;
- (int *)stdoutPipe;
- (int *)stderrPipe;
- (void)closePipes;
@end

@implementation ISHCommandContext {
    int _stdoutPipe[2];
    int _stderrPipe[2];
}
- (instancetype)init {
    if (self = [super init]) {
        _stdoutBuffer = [NSMutableString string];
        _stderrBuffer = [NSMutableString string];
        _stdoutPipe[0] = _stdoutPipe[1] = -1;
        _stderrPipe[0] = _stderrPipe[1] = -1;
    }
    return self;
}
- (int *)stdoutPipe { return _stdoutPipe; }
- (int *)stderrPipe { return _stderrPipe; }
- (void)closePipes {
    if (_stdoutPipe[0] >= 0) close(_stdoutPipe[0]);
    if (_stdoutPipe[1] >= 0) close(_stdoutPipe[1]);
    if (_stderrPipe[0] >= 0) close(_stderrPipe[0]);
    if (_stderrPipe[1] >= 0) close(_stderrPipe[1]);
    _stdoutPipe[0] = _stdoutPipe[1] = -1;
    _stderrPipe[0] = _stderrPipe[1] = -1;
}
- (void)dealloc { [self closePipes]; }
@end

#pragma mark - ISHBridge

@implementation ISHBridge

static BOOL _booted = NO;
static NSMutableDictionary<NSNumber *, ISHCommandContext *> *_activeExecutions;
static dispatch_queue_t _readerQueue;
static dispatch_once_t _onceToken;

+ (void)initialize {
    if (self != [ISHBridge class]) return;
    _activeExecutions = [NSMutableDictionary dictionary];
    dispatch_once(&_onceToken, ^{
        _readerQueue = dispatch_queue_create("com.ish.bridge.reader", DISPATCH_QUEUE_CONCURRENT);
    });
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(processDidExit:)
                                                 name:kISHBridgeExitNotification
                                               object:nil];
}

#pragma mark 引导

+ (int)bootWithRootFSPath:(NSString *)rootFSPath {
    if (_booted) return 0;

    BOOL isDir = NO;
    if (![[NSFileManager defaultManager] fileExistsAtPath:rootFSPath isDirectory:&isDir] || !isDir) {
        NSLog(@"[ISHBridge] rootfs path not found: %@", rootFSPath);
        return -1;
    }

    // fakefs 约定：mount_root 收到的是 <rootfs>/data（CLI 会自动追加 /data，
    // iSH AppDelegate 手动追加）。这里与二者保持一致。
    NSString *dataPath = [rootFSPath stringByAppendingPathComponent:@"data"];
    const char *root = [dataPath fileSystemRepresentation];
    int err = mount_root(&fakefs, root);
    if (err < 0) {
        NSLog(@"[ISHBridge] mount_root failed: %d", err);
        return err;
    }

    err = become_first_process();
    if (err < 0) {
        NSLog(@"[ISHBridge] become_first_process failed: %d", err);
        return err;
    }

    // 建立 /dev 设备节点（幂等）。
    generic_mknodat(AT_PWD, "/dev/tty1", S_IFCHR|0666, dev_make(TTY_CONSOLE_MAJOR, 1));
    generic_mknodat(AT_PWD, "/dev/tty", S_IFCHR|0666, dev_make(TTY_ALTERNATE_MAJOR, DEV_TTY_MINOR));
    generic_mknodat(AT_PWD, "/dev/console", S_IFCHR|0666, dev_make(TTY_ALTERNATE_MAJOR, DEV_CONSOLE_MINOR));
    generic_mknodat(AT_PWD, "/dev/ptmx", S_IFCHR|0666, dev_make(TTY_ALTERNATE_MAJOR, DEV_PTMX_MINOR));
    generic_mknodat(AT_PWD, "/dev/null", S_IFCHR|0666, dev_make(MEM_MAJOR, DEV_NULL_MINOR));
    generic_mknodat(AT_PWD, "/dev/zero", S_IFCHR|0666, dev_make(MEM_MAJOR, DEV_ZERO_MINOR));
    generic_mknodat(AT_PWD, "/dev/full", S_IFCHR|0666, dev_make(MEM_MAJOR, DEV_FULL_MINOR));
    generic_mknodat(AT_PWD, "/dev/random", S_IFCHR|0666, dev_make(MEM_MAJOR, DEV_RANDOM_MINOR));
    generic_mknodat(AT_PWD, "/dev/urandom", S_IFCHR|0666, dev_make(MEM_MAJOR, DEV_URANDOM_MINOR));
    generic_mkdirat(AT_PWD, "/dev/pts", 0755);
    generic_setattrat(AT_PWD, "/", (struct attr){.type = attr_mode, .mode = 0755}, false);

    // 挂载 /proc 与 /dev/pts（ps / apk / Python 依赖）。
    do_mount(&procfs, "proc", "/proc", "", 0);
    do_mount(&devptsfs, "devpts", "/dev/pts", "", 0);

    // 用宿主 realfs fd 提供 guest stdio（无需 WKWebView 控制台）。
    create_piped_stdio();

    // 退出/崩溃钩子。
    exit_hook = ish_bridge_handle_exit;
    die_handler = ish_bridge_handle_die;

    // 让 fakefs 记录 data/ 的绝对路径，供 bind mount 解析使用。
    fakefs_set_rootfs_data_path([dataPath fileSystemRepresentation]);

    _booted = YES;
    NSLog(@"[ISHBridge] boot OK, rootfs=%@", rootFSPath);
    return 0;
}

+ (BOOL)isBooted { return _booted; }

#pragma mark Bind mount

+ (int)bindMountGuestPath:(NSString *)guestPath hostPath:(NSString *)hostPath readOnly:(BOOL)readOnly {
    if (!_booted) return -1;
    return fakefs_bind_mount([guestPath fileSystemRepresentation],
                             [hostPath fileSystemRepresentation], readOnly);
}

+ (int)unmountGuestPath:(NSString *)guestPath {
    if (!_booted) return -1;
    return fakefs_bind_unmount([guestPath fileSystemRepresentation]);
}

#pragma mark 命令执行

/// 在启动失败（未进入内核）时，保证 completion 仍被回调一次，避免 Swift 侧 continuation 挂起。
+ (void)failContext:(ISHCommandContext *)ctx code:(int)code message:(NSString *)message {
    ISHCommandResult *r = [[ISHCommandResult alloc] init];
    r.exitCode = code;
    r.pid = -1;
    r.output = @"";
    r.errorOutput = message;
    r.duration = 0;
    ISHCommandCompletion cb = ctx.completion;
    if (cb) {
        dispatch_async(dispatch_get_main_queue(), ^{ cb(r); });
    }
}

+ (int)executeCommand:(NSString *)command
         lineCallback:(nullable ISHLineCallback)lineCallback
           completion:(nullable ISHCommandCompletion)completion {
    if (!_booted) {
        if (completion) {
            ISHCommandResult *r = [[ISHCommandResult alloc] init];
            r.exitCode = -1; r.output = @""; r.errorOutput = @"Linux 引擎尚未启动";
            dispatch_async(dispatch_get_main_queue(), ^{ completion(r); });
        }
        return -1;
    }

    ISHCommandContext *ctx = [[ISHCommandContext alloc] init];
    ctx.lineCallback = lineCallback;
    ctx.completion = completion;
    ctx.startTime = [NSDate date];

    if (pipe([ctx stdoutPipe]) < 0 || pipe([ctx stderrPipe]) < 0) {
        [ctx closePipes];
        [self failContext:ctx code:-1 message:@"无法创建输出管道"];
        return -1;
    }
    fcntl([ctx stdoutPipe][0], F_SETFL, O_NONBLOCK);
    fcntl([ctx stderrPipe][0], F_SETFL, O_NONBLOCK);

    struct task *saved_current = current;
    int err = become_new_init_child();
    if (err < 0) {
        current = saved_current;
        [ctx closePipes];
        [self failContext:ctx code:err message:@"创建 guest 进程失败"];
        return err;
    }
    struct task *task = current;

    // stdin -> /dev/null；stdout/stderr -> 宿主 pipe（经 realfs_fdops 桥接）。
    struct fd *stdinFd = adhoc_fd_create(&realfs_fdops);
    if (stdinFd) {
        stdinFd->real_fd = open("/dev/null", O_RDONLY);
        task->files->files[0] = stdinFd;
    }
    struct fd *stdoutFd = adhoc_fd_create(&realfs_fdops);
    if (stdoutFd) {
        stdoutFd->real_fd = dup([ctx stdoutPipe][1]);
        task->files->files[1] = stdoutFd;
    }
    struct fd *stderrFd = adhoc_fd_create(&realfs_fdops);
    if (stderrFd) {
        stderrFd->real_fd = dup([ctx stderrPipe][1]);
        task->files->files[2] = stderrFd;
    }

    // 关闭父进程写端，使读端能收到 EOF。
    close([ctx stdoutPipe][1]); [ctx stdoutPipe][1] = -1;
    close([ctx stderrPipe][1]); [ctx stderrPipe][1] = -1;

    // argv: /bin/sh -c <command>，NUL 分隔、双 NUL 结尾。
    const char *prefix = "/bin/sh\0-c\0";
    size_t prefixLen = strlen("/bin/sh") + 1 + strlen("-c") + 1; // 含两个 NUL
    NSString *fullCommand = command ? command : @"";
    const char *cmdCStr = [fullCommand UTF8String];
    size_t cmdLen = strlen(cmdCStr) + 1;
    char *argvBuf = (char *)calloc(prefixLen + cmdLen + 1, sizeof(char));
    memcpy(argvBuf, prefix, prefixLen);
    memcpy(argvBuf + prefixLen, cmdCStr, cmdLen);
    // argvBuf 末尾已由 calloc 置零，形成双 NUL 结尾。

    // envp（双 NUL 结尾）。
    const char *envp =
        "TERM=xterm-256color\0"
        "HOME=/root\0"
        "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin\0"
        "PYTHONMALLOC=malloc\0";

    err = do_execve("/bin/sh", 3, argvBuf, envp);
    free(argvBuf);
    if (err < 0) {
        current = saved_current;
        [ctx closePipes];
        NSLog(@"[ISHBridge] do_execve failed: %d", err);
        [self failContext:ctx code:err message:@"执行 /bin/sh 失败"];
        return err;
    }

    ctx.guestPid = task->pid;
    task_start(task);
    current = saved_current;

    @synchronized(_activeExecutions) {
        _activeExecutions[@(ctx.guestPid)] = ctx;
    }

    [self startReaderForPipe:[ctx stdoutPipe][0] context:ctx isStdErr:NO];
    [self startReaderForPipe:[ctx stderrPipe][0] context:ctx isStdErr:YES];

    return ctx.guestPid;
}

+ (nullable ISHCommandResult *)executeCommandSync:(NSString *)command timeout:(NSTimeInterval)timeout {
    ISHCommandContext *ctx = [[ISHCommandContext alloc] init];
    ctx.waitSemaphore = dispatch_semaphore_create(0);
    ctx.startTime = [NSDate date];

    __block ISHCommandResult *result = nil;
    int pid = [self executeCommand:command
                      lineCallback:nil
                        completion:^(ISHCommandResult *r) {
        result = r;
        dispatch_semaphore_signal(ctx.waitSemaphore);
    }];
    if (pid < 0) return nil;

    dispatch_time_t t = timeout > 0
        ? dispatch_time(DISPATCH_TIME_NOW, (int64_t)(timeout * NSEC_PER_SEC))
        : DISPATCH_TIME_FOREVER;
    long waited = dispatch_semaphore_wait(ctx.waitSemaphore, t);
    if (waited != 0) {
        [self killProcess:pid signal:SIGKILL_];
        ISHCommandResult *r = [[ISHCommandResult alloc] init];
        r.exitCode = -1; r.pid = pid; r.timedOut = YES;
        r.output = @""; r.errorOutput = @"";
        return r;
    }
    return result;
}

+ (BOOL)killProcess:(int)pid signal:(int)signal {
    if (!_booted) return NO;
    struct siginfo_ info = SIGINFO_NIL;
    lock(&pids_lock);
    struct task *task = pid_get_task((dword_t)pid);
    if (task) send_signal(task, signal, info);
    unlock(&pids_lock);
    return task != NULL;
}

+ (NSString *)engineVersion {
    return @"iSH ARM64 (OpenMinis/ish-arm64) · Alpine Linux · GPLv3";
}

#pragma mark 进程退出处理

+ (void)processDidExit:(NSNotification *)notification {
    int pid = [notification.userInfo[@"pid"] intValue];
    int code = [notification.userInfo[@"code"] intValue];

    ISHCommandContext *ctx;
    @synchronized(_activeExecutions) {
        ctx = _activeExecutions[@(pid)];
        if (!ctx) return;
        [_activeExecutions removeObjectForKey:@(pid)];
    }
    if (ctx.isCompleted) return;
    ctx.isCompleted = YES;

    ISHCommandResult *r = [[ISHCommandResult alloc] init];
    r.exitCode = code;
    r.pid = pid;
    r.duration = -[ctx.startTime timeIntervalSinceNow];
    @synchronized(ctx.stdoutBuffer) { r.output = [ctx.stdoutBuffer copy]; }
    @synchronized(ctx.stderrBuffer) { r.errorOutput = [ctx.stderrBuffer copy]; }

    // 给 reader 一点时间冲刷残余数据后再回调。
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 80 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        [ctx closePipes];
        ISHCommandCompletion cb = ctx.completion;
        if (cb) cb(r);
        if (ctx.waitSemaphore) dispatch_semaphore_signal(ctx.waitSemaphore);
    });
}

#pragma mark 管道读取

+ (void)startReaderForPipe:(int)fd context:(ISHCommandContext *)ctx isStdErr:(BOOL)isStdErr {
    dispatch_async(_readerQueue, ^{
        [self readPipe:fd context:ctx isStdErr:isStdErr];
    });
}

+ (void)readPipe:(int)fd context:(ISHCommandContext *)ctx isStdErr:(BOOL)isStdErr {
    char buffer[4096];
    NSMutableString *lineBuffer = [NSMutableString string];
    NSMutableString *outputBuffer = isStdErr ? ctx.stderrBuffer : ctx.stdoutBuffer;
    ISHLineCallback cb = ctx.lineCallback;
    BOOL err = isStdErr;

    while (!ctx.isCompleted) {
        ssize_t n = read(fd, buffer, sizeof(buffer) - 1);
        if (n > 0) {
            buffer[n] = '\0';
            NSString *chunk = [[NSString alloc] initWithBytes:buffer length:n encoding:NSUTF8StringEncoding];
            if (!chunk) chunk = [[NSString alloc] initWithBytes:buffer length:n encoding:NSISOLatin1StringEncoding];
            if (!chunk) continue;
            [lineBuffer appendString:chunk];
            [self drainLines:lineBuffer context:ctx outputBuffer:outputBuffer isStdErr:isStdErr];
        } else if (n == 0) {
            break;
        } else {
            if (errno == EAGAIN || errno == EWOULDBLOCK) { usleep(10000); continue; }
            break;
        }
    }
    if (lineBuffer.length > 0) {
        @synchronized(outputBuffer) { [outputBuffer appendString:lineBuffer]; }
        if (cb) {
            NSString *copied = [lineBuffer copy];
            dispatch_async(dispatch_get_main_queue(), ^{ cb(copied, err); });
        }
    }
}

+ (void)drainLines:(NSMutableString *)lineBuffer
           context:(ISHCommandContext *)ctx
      outputBuffer:(NSMutableString *)outputBuffer
          isStdErr:(BOOL)isStdErr {
    ISHLineCallback cb = ctx.lineCallback;
    BOOL err = isStdErr;
    while (YES) {
        NSRange r = [lineBuffer rangeOfString:@"\n"];
        if (r.location == NSNotFound) break;
        NSString *line = [lineBuffer substringToIndex:r.location];
        [lineBuffer deleteCharactersInRange:NSMakeRange(0, r.location + 1)];
        @synchronized(outputBuffer) {
            [outputBuffer appendString:line];
            [outputBuffer appendString:@"\n"];
        }
        if (cb) {
            NSString *copied = [line copy];
            dispatch_async(dispatch_get_main_queue(), ^{ cb(copied, err); });
        }
    }
}

@end
