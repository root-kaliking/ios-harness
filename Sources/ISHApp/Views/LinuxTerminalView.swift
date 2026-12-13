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
        TerminalLine(text: "ISH Linux userland (WASI preview1)", kind: .system),
        TerminalLine(text: "输入 help 查看可用命令。", kind: .system)
    ]
    @State private var isRunning = false
    @State private var scrollID = UUID()

    private let sandbox = LinuxSandboxService.shared
    private let quickCommands = ["help", "pwd", "ls -la /", "uname", "date", "echo hello"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // 环境状态
                HStack(spacing: 8) {
                    Image(systemName: "terminal")
                    Text("Linux 用户态沙箱")
                        .font(.headline)
                    Spacer()
                    Circle()
                        .fill(sandbox.isEnabled ? Color.green : Color.gray)
                        .frame(width: 8, height: 8)
                    Text(sandbox.isEnabled ? "运行中" : "已关闭")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .ishGlassCard(tint: .blue)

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
                // 终端手动执行视为用户已确认（approved=true）。
                let result = try await sandbox.execute(command: cmd, approved: true)
                if !result.stdout.isEmpty {
                    lines.append(TerminalLine(text: result.stdout, kind: .output))
                }
                if !result.stderr.isEmpty {
                    lines.append(TerminalLine(text: result.stderr, kind: .error))
                }
                if result.exitCode != 0 {
                    lines.append(TerminalLine(text: "[exit \(result.exitCode)]", kind: .error))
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
