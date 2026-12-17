//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI

/// ISH Linux 用户态终端：直接执行真实编译的 Unix 命令。
/// AI 通过 linux_exec 工具使用同一沙箱；本视图供用户手动查看与操作。
struct LinuxTerminalView: View {
    @State private var command = ""
    @State private var lines: [TerminalLine] = [
        TerminalLine(text: "ISH Linux · Alpine (内嵌 iSH ARM64 引擎)", kind: .system),
        TerminalLine(text: "真 Linux 环境，可用 apk 安装 python3 / nodejs / npm。", kind: .system),
        TerminalLine(text: "输入命令开始，例如：apk add python3", kind: .system)
    ]
    @State private var isRunning = false
    @State private var scrollID = UUID()
    @State private var engineReady = false

    private let engine = ISHLinuxService.shared
    private let quickCommands = ["pwd", "ls -la /", "uname -a", "cat /etc/os-release", "apk --version", "python3 --version"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // 环境状态
                HStack(spacing: 8) {
                    Image(systemName: "terminal")
                    Text("内嵌 Linux 引擎")
                        .font(.headline)
                    Spacer()
                    Circle()
                        .fill(engineReady ? Color.green : Color.orange)
                        .frame(width: 8, height: 8)
                    Text(engineReady ? "运行中" : "启动中…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .ishGlassCard(tint: .blue)
                .task {
                    let ready = await engine.bootIfNeeded()
                    await MainActor.run { engineReady = ready }
                }

                // 输出区
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(lines) { line in
                        Text(line.text)
                            .font(.system(.footnote, design: .monospaced))
                            .foregroundStyle(line.color)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.black.opacity(0.85))
                )
                .id(scrollID)

                // 快捷命令
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(quickCommands, id: \.self) { cmd in
                            Button(cmd) { command = cmd }
                                .font(.caption)
                                .buttonStyle(.bordered)
                        }
                    }
                }

                // 输入区
                HStack(spacing: 8) {
                    TextField("输入命令，如 ls -la /", text: $command)
                        .textFieldStyle(.roundedBorder)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit { runCommand() }
                    Button {
                        runCommand()
                    } label: {
                        if isRunning {
                            ProgressView()
                        } else {
                            Image(systemName: "play.fill")
                        }
                    }
                    .disabled(isRunning || command.trimmingCharacters(in: .whitespaces).isEmpty)
                    .buttonStyle(.borderedProminent)
                }

                Text("只读命令可直接在只读模式运行；写命令（mkdir/touch/rm）需先在设置中开启 Linux 读写模式。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding()
        }
        .navigationTitle("Linux 终端")
        .navigationBarTitleDisplayMode(.inline)
        .ishAmbientBackground()
    }

    private func runCommand() {
        let cmd = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty, !isRunning else { return }
        command = ""
        lines.append(TerminalLine(text: "$ \(cmd)", kind: .command))
        isRunning = true
        Task {
            do {
                // 优先用真 iSH 引擎逐行输出；失败回退 WASI 沙箱。
                if ToolExecutor.useNativeLinuxEngine {
                    let result = try await engine.executeStreaming(command: cmd) { line, isErr in
                        Task { @MainActor in
                            lines.append(TerminalLine(text: line, kind: isErr ? .error : .output))
                            scrollID = UUID()
                        }
                    }
                    if result.exitCode != 0 {
                        lines.append(TerminalLine(text: "[exit \(result.exitCode)]", kind: .error))
                    }
                } else {
                    let result = try await LinuxSandboxService.shared.execute(command: cmd, approved: true)
                    if !result.stdout.isEmpty { lines.append(TerminalLine(text: result.stdout, kind: .output)) }
                    if !result.stderr.isEmpty { lines.append(TerminalLine(text: result.stderr, kind: .error)) }
                    if result.exitCode != 0 {
                        lines.append(TerminalLine(text: "[exit \(result.exitCode)]", kind: .error))
                    }
                }
            } catch {
                lines.append(TerminalLine(text: "错误：\(error.localizedDescription)", kind: .error))
            }
            isRunning = false
            scrollID = UUID()
        }
    }
}

// MARK: - 终端行

private struct TerminalLine: Identifiable {
    enum Kind {
        case system, command, output, error
    }
    let id = UUID()
    let text: String
    let kind: Kind

    var color: Color {
        switch kind {
        case .system: return .gray
        case .command: return .green
        case .output: return .white
        case .error: return .red
        }
    }
}
