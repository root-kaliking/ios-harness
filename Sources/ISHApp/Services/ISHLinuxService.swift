//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors.
//
//  ISH 真 Linux 引擎服务层
//  ------------------------------------------------------------------
//  封装 Sources/ISHBridge 的 Objective-C 桥接，把内嵌的 iSH ARM64 内核
//  （Alpine Linux + apk，GPLv3）接入 Swift：
//   - 首次启动把 App bundle 里预生成的 fakefs rootfs 解压到 Documents；
//   - boot 内核（幂等）；
//   - 以 async 方式执行 `/bin/sh -c`，输出与退出码封装成 LinuxCommandResult，
//     与既有 WASI 沙箱接口一致，方便 ToolExecutor 无缝切换。
//
//  这是"真 Linux"路径：可 apk add python3/nodejs/npm、可多进程、可持久化。

import Foundation
import Compression

// MARK: - 引擎错误

enum ISHLinuxError: LocalizedError {
    case rootfsNotFound
    case rootfsPrepareFailed(String)
    case bootFailed(Int32)
    case notBooted
    case executionFailed(String)

    var errorDescription: String? {
        switch self {
        case .rootfsNotFound:
            return "找不到内嵌 Linux 根文件系统（rootfs.tar.gz）。"
        case .rootfsPrepareFailed(let d):
            return "Linux 根文件系统准备失败：\(d)"
        case .bootFailed(let code):
            return "Linux 内核启动失败（错误码 \(code)）。"
        case .notBooted:
            return "Linux 内核尚未启动。"
        case .executionFailed(let d):
            return "Linux 命令执行失败：\(d)"
        }
    }
}

// MARK: - 服务

/// ISH 真 Linux 引擎。线程安全，可在任意 async 上下文调用。
final class ISHLinuxService {

    static let shared = ISHLinuxService()

    /// rootfs 在 App 沙箱中的可写位置（fakefs 根目录，含 data/ 与 meta.db）。
    private(set) var rootFSPath: String = ""

    /// 是否可用（引擎已成功 boot）。
    private var started = false
    private let lock = NSLock()

    /// 引擎版本串（供设置页展示）。
    var engineVersion: String { ISHBridge.engineVersion() }

    /// 是否已 boot（线程安全读取）。
    var isReady: Bool {
        lock.lock(); defer { lock.unlock() }
        return started
    }

    private init() {}

    // MARK: - 准备 rootfs

    /// 计算 rootfs 目标路径（Documents/.ish-rootfs），确保目录就绪。
    private func ensureRootFSDirectory() throws -> URL {
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            throw ISHLinuxError.rootfsPrepareFailed("无法定位 Documents 目录")
        }
        let root = docs.appendingPathComponent(".ish-rootfs", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        } catch {
            throw ISHLinuxError.rootfsPrepareFailed(error.localizedDescription)
        }
        return root
    }

    /// 准备 rootfs：若尚未导入，则从 App bundle 里的 rootfs.tar.gz 解压到可写目录。
    /// fakefs 目录结构为 <rootfs>/{data/,meta.db}；解压后传给内核的是其 data/ 子目录。
    private func prepareRootFSIfNeeded() throws -> String {
        let root = try ensureRootFSDirectory()

        // 判定是否已导入：存在 meta.db 且 data/ 子目录存在。
        let metaDB = root.appendingPathComponent("meta.db")
        let dataDir = root.appendingPathComponent("data", isDirectory: true)
        var isDir: ObjCBool = false
        let ready = FileManager.default.fileExists(atPath: metaDB.path)
            && FileManager.default.fileExists(atPath: dataDir.path, isDirectory: &isDir)
            && isDir.boolValue

        if !ready {
            guard let archive = Bundle.main.url(forResource: "rootfs", withExtension: "tar.gz") else {
                throw ISHLinuxError.rootfsNotFound
            }
            try Self.extractTarGz(archive, to: root)
            LogService.shared.info("已导入内嵌 Linux rootfs", subsystem: "ISH")
        }

        #if DEBUG
        // 开发预览兜底：SwiftPM 可执行目标下 Bundle.main 可能不含资源。
        if !FileManager.default.fileExists(atPath: metaDB.path) {
            let candidates = [
                FileManager.default.currentDirectoryPath + "/Sources/ISHApp/Resources/rootfs.tar.gz",
                "/workspace/ios-harness/Sources/ISHApp/Resources/rootfs.tar.gz"
            ]
            for path in candidates where FileManager.default.fileExists(atPath: path) {
                if (try? Self.extractTarGz(URL(fileURLWithPath: path), to: root)) != nil {
                    LogService.shared.info("已导入 Linux rootfs（DEBUG 本地兜底）", subsystem: "ISH")
                    break
                }
            }
        }
        #endif

        return root.path
    }

    /// 解析 tar 头中的八进制数字串（可能含前导/尾随空格与 NUL）。
    private static func parseOctal(_ s: String) -> Int {
        var value = 0
        for ch in s.utf8 {
            if ch >= 48 && ch <= 55 { value = value * 8 + Int(ch - 48) }
            else if ch == 0 || ch == 32 { continue }
            else { break }
        }
        return value
    }

    /// 纯 Swift 解压 tar.gz：用系统 Compression 框架做 gzip 解压，再解析 tar 头。
    /// 不依赖 /usr/bin/tar（TrollStore 环境不保证存在），也不引入 libarchive。
    private static func extractTarGz(_ archive: URL, to destination: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)

        let compressed = try Data(contentsOf: archive)
        let decompressed = try gunzip(compressed)
        try extractTar(decompressed, to: destination)
    }

    /// 用 Compression 框架的 gzip 解压。
    private static func gunzip(_ data: Data) throws -> Data {
        var output = Data()
        let filter = try OutputFilter(.decompress, using: .gzip) { chunk in
            output.append(chunk)
        }
        try data.withUnsafeBytes { raw in
            if let base = raw.baseAddress {
                try filter.write(base, count: data.count)
            }
        }
        try filter.finalize()
        return output
    }

    /// 解析 ustar tar 流：512 字节头 + 八进制 size，支持普通文件/目录/符号链接。
    private static func extractTar(_ data: Data, to destination: URL) throws {
        let fm = FileManager.default
        var offset = 0
        let blockSize = 512

        while offset + blockSize <= data.count {
            let header = data.subdata(in: offset..<(offset + blockSize))
            offset += blockSize

            // 全零块表示 tar 结束。
            if header.allSatisfy({ $0 == 0 }) { break }

            // name[100], mode[8], uid[8], gid[8], size[12], mtime[12], chksum[8], typeflag[1], linkname[100]
            func cString(_ range: Range<Int>) -> String {
                let bytes = header.subdata(in: range).prefix { $0 != 0 }
                return String(decoding: bytes, as: UTF8.self)
            }
            let name = cString(0..<100)
            let prefix = cString(345..<500)
            let fullName = prefix.isEmpty ? name : "\(prefix)/\(name)"
            let typeFlag = header[156]
            let sizeStr = cString(124..<136).trimmingCharacters(in: .whitespaces)
            let fileSize = Self.parseOctal(sizeStr)

            guard !fullName.isEmpty else { continue }
            let target = destination.appendingPathComponent(fullName)

            // 防目录穿越。
            let destPath = destination.standardizedFileURL.path + "/"
            guard target.standardizedFileURL.path.hasPrefix(destPath) || target.standardizedFileURL.path == destination.standardizedFileURL.path else {
                continue
            }

            if typeFlag == UInt8(ascii: "5") { // 目录
                try? fm.createDirectory(at: target, withIntermediateDirectories: true)
            } else if typeFlag == UInt8(ascii: "2") { // 符号链接
                // linkname 常为相对路径（如 busybox applet），必须原样保留，
                // 不能用 URL(fileURLWithPath:)（会基于 cwd 绝对化导致链接断裂）。
                let link = cString(157..<257)
                try? fm.createSymbolicLink(atPath: target.path, withDestinationPath: link)
            } else if typeFlag == UInt8(ascii: "1") { // 硬链接
                let link = cString(157..<257)
                let src = destination.appendingPathComponent(link)
                try? fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? fm.linkItem(at: src, to: target)
            } else if typeFlag == UInt8(ascii: "0") || typeFlag == 0 { // 普通文件
                try? fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                let end = min(offset + fileSize, data.count)
                if end > offset {
                    let payload = data.subdata(in: offset..<end)
                    try? payload.write(to: target)
                }
            }
            // 跳到下一个 512 对齐块。
            offset += ((fileSize + 511) / 512) * 512
        }
    }

    // MARK: - Boot

    /// 引导内核（幂等）。返回是否就绪。
    @discardableResult
    func bootIfNeeded() async -> Bool {
        lock.lock()
        if started {
            lock.unlock()
            return true
        }
        lock.unlock()

        // 准备 rootfs 与 boot 是同步重型操作，放到后台队列。
        let ok = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let path = try self.prepareRootFSIfNeeded()
                    let code = ISHBridge.boot(withRootFSPath: path)
                    if code < 0 {
                        LogService.shared.error("ISH boot 失败：\(code)", subsystem: "ISH")
                        cont.resume(returning: false)
                        return
                    }
                    self.lock.lock()
                    self.rootFSPath = path
                    self.started = true
                    self.lock.unlock()
                    LogService.shared.info("ISH 引擎就绪：\(ISHBridge.engineVersion())", subsystem: "ISH")
                    cont.resume(returning: true)
                } catch {
                    LogService.shared.error("ISH 准备失败：\(error.localizedDescription)", subsystem: "ISH")
                    cont.resume(returning: false)
                }
            }
        }
        return ok
    }

    // MARK: - 命令执行

    /// 执行一条 shell 命令，返回与 WASI 沙箱一致的结果类型。
    @discardableResult
    func execute(command: String, timeout: TimeInterval = 60) async throws -> LinuxCommandResult {
        guard await bootIfNeeded() else {
            throw ISHLinuxError.notBooted
        }
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return LinuxCommandResult(command: trimmed, stdout: "", stderr: "", exitCode: 0)
        }

        LogService.shared.info("ISH 执行：\(trimmed)", subsystem: "ISH")

        // ISHBridge 的同步 API 在后台队列执行，避免阻塞主线程；用 continuation 桥接 async。
        let result: ISHCommandResult? = await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let r = ISHBridge.executeCommandSync(trimmed, timeout: timeout)
                cont.resume(returning: r)
            }
        }

        guard let r = result else {
            throw ISHLinuxError.executionFailed("命令未能启动")
        }
        return LinuxCommandResult(
            command: trimmed,
            stdout: r.output,
            stderr: r.errorOutput,
            exitCode: UInt32(bitPattern: r.exitCode)
        )
    }

    /// 执行并追加流式输出（供终端视图逐行刷新）。
    func executeStreaming(
        command: String,
        onLine: @escaping (String, Bool) -> Void
    ) async throws -> LinuxCommandResult {
        guard await bootIfNeeded() else {
            throw ISHLinuxError.notBooted
        }
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)

        let result: ISHCommandResult? = await withCheckedContinuation { cont in
            ISHBridge.executeCommand(trimmed, lineCallback: { line, isErr in
                onLine(line, isErr)
            }) { r in
                cont.resume(returning: r)
            }
            // 注意：PID<0 时 completion 也会在主队列回调（桥接层保证），故无需额外分支。
        }

        guard let r = result else {
            throw ISHLinuxError.executionFailed("命令未能启动")
        }
        return LinuxCommandResult(
            command: trimmed,
            stdout: r.output,
            stderr: r.errorOutput,
            exitCode: UInt32(bitPattern: r.exitCode)
        )
    }

    // MARK: - Bind mount

    /// 把宿主目录挂载进 guest（如把 Documents/Work 挂到 /mnt/work）。
    func bindMount(guestPath: String, hostPath: String, readOnly: Bool) -> Int32 {
        ISHBridge.bindMount(guestPath: guestPath, hostPath: hostPath, readOnly: readOnly)
    }
}
