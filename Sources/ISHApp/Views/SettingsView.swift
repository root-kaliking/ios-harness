//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI

/// 全局设置页：主题、系统提示词、导入导出、缓存、以及各子页面入口。
struct SettingsView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.ishUIStyle) private var uiStyle
    @State private var showClearConfirm = false
    @State private var showImport = false
    @State private var showKeyManagement = false
    @State private var showAbout = false
    @State private var exportURL: URL?
    @State private var showExport = false
    @State private var importMessage: String?
    @State private var showImportResult = false
    @State private var cacheBytes: Int64 = 0
    @State private var showClearCacheConfirm = false
    @State private var jitStatus: JITRuntimeStatus = .interpreter

    var body: some View {
        List {
            Section {
                Picker("主题", selection: $appState.theme) {
                    ForEach(ThemePreference.allCases) { theme in
                        Text(theme.title).tag(theme)
                    }
                }
                Picker("界面风格", selection: $appState.uiStyle) {
                    ForEach(UIStylePreference.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
            } header: { Text("外观") } footer: {
                Text("「液态玻璃」使用材质与高光描边呈现通透质感；更改后立即生效。")
            }

            Section {
                NavigationLink {
                    ModelConfigView()
                } label: {
                    Label("模型配置", systemImage: "cpu")
                }
                Button {
                    showKeyManagement = true
                } label: {
                    Label("密钥管理", systemImage: "key.fill")
                        .foregroundStyle(.primary)
                }
            } header: { Text("模型与密钥") }

            Section {
                NavigationLink {
                    SystemPromptEditView(prompt: Binding(
                        get: { appState.systemPrompt },
                        set: { appState.saveSystemPrompt($0) }
                    ))
                } label: {
                    Label("系统提示词", systemImage: "text.bubble")
                }
                NavigationLink {
                    PromptLibraryView()
                } label: {
                    Label("提示词库", systemImage: "text.book.closed")
                }
                Picker("上下文策略", selection: $appState.contextPolicy) {
                    ForEach(ContextPolicy.allCases) { policy in
                        Text(policy.title).tag(policy)
                    }
                }
            } header: { Text("对话") } footer: {
                Text("上下文策略决定长会话如何裁剪旧消息；窗口大小在每个模型预设中配置。")
            }

            Section {
                NavigationLink {
                    UsageStatsView()
                } label: {
                    Label("用量与费用", systemImage: "chart.bar")
                }
                NavigationLink {
                    PriceRulesView()
                } label: {
                    Label("计价规则", systemImage: "dollarsign.circle")
                }
                NavigationLink {
                    PriceCatalogView()
                } label: {
                    Label("每日价格目录", systemImage: "cloud.arrow.down")
                }
            } header: { Text("用量") } footer: {
                Text("费用为本地估算（USD），仅供参考，实际账单以服务商为准。价格目录每日自动更新。")
            }

            Section {
                Button {
                    exportSessions()
                } label: {
                    Label("导出会话 JSON", systemImage: "square.and.arrow.up")
                        .foregroundStyle(.primary)
                }
                Button {
                    exportMarkdown()
                } label: {
                    Label("导出会话 Markdown", systemImage: "doc.text")
                        .foregroundStyle(.primary)
                }
                Button {
                    exportPDF()
                } label: {
                    Label("导出会话 PDF", systemImage: "doc.richtext")
                        .foregroundStyle(.primary)
                }
                Button {
                    showImport = true
                } label: {
                    Label("导入会话 JSON", systemImage: "square.and.arrow.down")
                        .foregroundStyle(.primary)
                }
                Button(role: .destructive) {
                    showClearConfirm = true
                } label: {
                    Label("清除全部会话", systemImage: "trash")
                }
            } header: { Text("数据") } footer: {
                Text("JSON 用于再导入；Markdown / PDF 便于阅读分享。均不含 API 密钥。导入将追加到现有会话。")
            }

            Section {
                Toggle("iCloud 同步", isOn: Binding(
                    get: { appState.iCloudSyncEnabled },
                    set: { appState.setiCloudSync($0) }
                ))
                .disabled(!iCloudSyncService.isAvailable)
                Button {
                    appState.uploadToiCloud()
                } label: {
                    Label("立即上传到 iCloud", systemImage: "icloud.and.arrow.up")
                        .foregroundStyle(.primary)
                }
                .disabled(!appState.iCloudSyncEnabled || !iCloudSyncService.isAvailable)
            } header: { Text("跨设备") } footer: {
                Text(iCloudSyncService.isAvailable
                     ? "本地数据始终优先；仅当云端副本更新更晚时才覆盖。图片仅存本地，不跨设备同步。"
                     : "当前未登录 iCloud 或环境不支持（如 TrollStore 无签名安装），同步不可用。")
            }

            Section {
                HStack {
                    Label("缓存占用", systemImage: "internaldrive")
                    Spacer()
                    Text(cacheBytes == 0 ? "0 KB" : CacheManager.formatted(cacheBytes))
                        .foregroundStyle(.secondary)
                }
                Button(role: .destructive) {
                    showClearCacheConfirm = true
                } label: {
                    Label("清除缓存", systemImage: "trash.slash")
                }
            } header: { Text("缓存") } footer: {
                Text("清除网络响应缓存与临时导出文件，不影响会话、模型配置与密钥。")
            }

            Section {
                NavigationLink {
                    LinuxTerminalView()
                } label: {
                    Label("Linux 终端", systemImage: "terminal")
                }
                Toggle("使用内嵌真 Linux 引擎", isOn: Binding(
                    get: { ToolExecutor.useNativeLinuxEngine },
                    set: { ToolExecutor.useNativeLinuxEngine = $0 }
                ))
                Toggle("启用 Linux 沙箱", isOn: Binding(
                    get: { LinuxSandboxService.shared.isEnabled },
                    set: { LinuxSandboxService.shared.isEnabled = $0 }
                ))
                Toggle("允许写操作", isOn: Binding(
                    get: { LinuxSandboxService.shared.writeModeEnabled },
                    set: { LinuxSandboxService.shared.writeModeEnabled = $0 }
                ))
            } header: { Text("ISH Linux 引擎") } footer: {
                Text("内嵌 iSH ARM64 内核（Alpine Linux，GPLv3），可 apk add 安装 python3 / nodejs / npm 等任意软件包，支持多进程与持久化。关闭「真引擎」则退回轻量 WASI 沙箱（仅内置 coreutils）。AI 需在插件页授权「ISH Linux 沙箱」才会获得 linux_exec 工具。")
            }

            Section {
                NavigationLink {
                    LogViewer()
                } label: {
                    Label("诊断日志与崩溃报告", systemImage: "doc.text.magnifyingglass")
                }
                NavigationLink {
                    DebugConsoleView()
                } label: {
                    Label("请求调试面板", systemImage: "ladybeetle")
                }
                NavigationLink {
                    JITGuideView()
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Label("脚本引擎", systemImage: "chevron.left.forwardslash.chevron.right")
                            Spacer()
                            Text(jitStatus.title)
                                .font(.caption)
                                .foregroundStyle(jitStatus == .jitActive ? Color.green : Color.orange)
                        }
                        Text(JSScriptExecutor.engineStatus.title)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: { Text("诊断") } footer: {
                Text(JSScriptExecutor.engineStatus.detail + " 日志不含会话正文与 API 密钥；请求调试面板会记录请求体与 SSE 原文（密钥已脱敏），分享前请确认。")
            }

            Section {
                Button {
                    showAbout = true
                } label: {
                    Label("关于 ISH", systemImage: "info.circle")
                        .foregroundStyle(.primary)
                }
            } footer: {
                Text("ISH 独立 SwiftUI 原生开发，与 DSH、DeepSeek 无关。MIT 许可证。")
                    .font(.caption)
            }
        }
        .scrollContentBackground(uiStyle == .liquidGlass ? .hidden : .visible)
        .ishAmbientBackground()
        .navigationTitle("设置")
        .onAppear {
            cacheBytes = CacheManager.totalBytes()
            jitStatus = JITDetectionService.currentStatus()
        }
        .sheet(isPresented: $showKeyManagement) {
            NavigationStack {
                KeyManagementView()
                    .ishToolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { showKeyManagement = false }
                        }
                    }
            }
        }
        .sheet(isPresented: $showAbout) {
            NavigationStack {
                AboutView()
                    .ishToolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { showAbout = false }
                        }
                    }
            }
        }
        // URL 不遵守 Identifiable，故用 Bool 驱动；exportURL 在导出时已赋值。
        .sheet(isPresented: $showExport) {
            if let url = exportURL {
                ShareActivityView(url: url)
            }
        }
        .fileImporter(
            isPresented: $showImport,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            handleImport(result)
        }
        .alert("导入结果", isPresented: $showImportResult) {
            Button("好的", role: .cancel) { }
        } message: {
            Text(importMessage ?? "")
        }
        .alert("确认清除全部会话", isPresented: $showClearConfirm) {
            Button("取消", role: .cancel) { }
            Button("清除", role: .destructive) {
                appState.replaceSessions([])
            }
        } message: {
            Text("此操作将删除所有会话，不可撤销。建议先导出备份。")
        }
        .alert("确认清除缓存", isPresented: $showClearCacheConfirm) {
            Button("取消", role: .cancel) { }
            Button("清除", role: .destructive) {
                CacheManager.clear()
                cacheBytes = CacheManager.totalBytes()
            }
        } message: {
            Text("将清除网络响应缓存与临时导出文件，不影响会话、模型配置与密钥。")
        }
    }

    private func exportSessions() {
        do {
            let data = try SessionTransferService.exportData(sessions: appState.sessions)
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("ISH-sessions-\(ISO8601DateFormatter().string(from: Date())).json")
            try data.write(to: url, options: .atomic)
            exportURL = url
            showExport = true
        } catch {
            importMessage = "导出失败：\(error.localizedDescription)"
            showImportResult = true
        }
    }

    private func exportMarkdown() {
        let text = SessionExportService.markdown(sessions: appState.sessions)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ISH-sessions-\(ISO8601DateFormatter().string(from: Date())).md")
        do {
            try Data(text.utf8).write(to: url, options: .atomic)
            exportURL = url
            showExport = true
        } catch {
            importMessage = "导出失败：\(error.localizedDescription)"
            showImportResult = true
        }
    }

    private func exportPDF() {
        do {
            let data = try SessionExportService.pdf(sessions: appState.sessions)
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("ISH-sessions-\(ISO8601DateFormatter().string(from: Date())).pdf")
            try data.write(to: url, options: .atomic)
            exportURL = url
            showExport = true
        } catch {
            importMessage = "导出失败：\(error.localizedDescription)"
            showImportResult = true
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            importMessage = "无法读取文件：\(error.localizedDescription)"
            showImportResult = true
        case .success(let urls):
            guard let url = urls.first else { return }
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                let imported = try SessionTransferService.importData(data)
                var existing = appState.sessions
                // 按 id 去重：已存在的跳过，新增的追加
                let existingIDs = Set(existing.map { $0.id })
                let newSessions = imported.filter { !existingIDs.contains($0.id) }
                existing.insert(contentsOf: newSessions, at: 0)
                appState.replaceSessions(existing)
                importMessage = "成功导入 \(newSessions.count) 个会话（跳过 \(imported.count - newSessions.count) 个重复）。"
            } catch {
                importMessage = "导入失败：\(error.localizedDescription)"
            }
            showImportResult = true
        }
    }
}

/// 系统提示词编辑器：长度限制 + 非空校验。
private struct SystemPromptEditView: View {
    @Binding var prompt: String
    @Environment(\.dismiss) private var dismiss
    @State private var draft: String

    init(prompt: Binding<String>) {
        _prompt = prompt
        _draft = State(initialValue: prompt.wrappedValue)
    }

    var body: some View {
        Form {
            Section {
                TextEditor(text: $draft)
                    .frame(minHeight: 160)
                    .onChange(of: draft) { newValue in
                        if newValue.count > 4000 { draft = String(newValue.prefix(4000)) }
                    }
            } footer: {
                Text("最多 4000 字符。系统提示词将在每个新会话开头发送给模型。")
            }
        }
        .navigationTitle("系统提示词")
        .navigationBarTitleDisplayMode(.inline)
        .ishToolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    prompt = draft
                    dismiss()
                }
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }
}

#Preview {
    NavigationStack {
        SettingsView()
            .environmentObject(AppState())
    }
}
