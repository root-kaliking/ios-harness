//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI

/// 全局设置页：主题、系统提示词、导入导出、缓存、以及各子页面入口。
struct SettingsView: View {
    @EnvironmentObject private var appState: AppState
    @State private var showClearConfirm = false
    @State private var showExport = false
    @State private var showImport = false
    @State private var showKeyManagement = false
    @State private var showAbout = false

    var body: some View {
        List {
            Section("外观") {
                Picker("主题", selection: $appState.theme) {
                    ForEach(ThemePreference.allCases) { theme in
                        Text(theme.title).tag(theme)
                    }
                }
            }

            Section("模型与密钥") {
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
            }

            Section("对话") {
                NavigationLink {
                    SystemPromptEditView(prompt: Binding(
                        get: { appState.systemPrompt },
                        set: { appState.saveSystemPrompt($0) }
                    ))
                } label: {
                    Label("系统提示词", systemImage: "text.bubble")
                }
            }

            Section("数据") {
                Button {
                    showExport = true
                } label: {
                    Label("导出会话 JSON", systemImage: "square.and.arrow.up")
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
        .navigationTitle("设置")
        .sheet(isPresented: $showKeyManagement) {
            NavigationStack {
                KeyManagementView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { showKeyManagement = false }
                        }
                    }
            }
        }
        .sheet(isPresented: $showAbout) {
            NavigationStack {
                AboutView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { showAbout = false }
                        }
                    }
            }
        }
        .sheet(isPresented: $showExport) {
            ExportPlaceholderView()
        }
        .sheet(isPresented: $showImport) {
            ImportPlaceholderView()
        }
        .alert("确认清除全部会话", isPresented: $showClearConfirm) {
            Button("取消", role: .cancel) { }
            Button("清除", role: .destructive) { }
        } message: {
            Text("此操作将删除所有会话，不可撤销。建议先导出备份。")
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
                    .onChange(of: draft) { _, newValue in
                        if newValue.count > 4000 { draft = String(newValue.prefix(4000)) }
                    }
            } footer: {
                Text("最多 4000 字符。系统提示词将在每个新会话开头发送给模型。")
            }
        }
        .navigationTitle("系统提示词")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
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

/// 导入导出占位：下一阶段接版本化 JSON + 系统分享面板 / 文件选择器。
private struct ExportPlaceholderView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 44))
                    .foregroundStyle(.secondary)
                Text("导出会话 JSON")
                    .font(.headline)
                Text("骨架阶段：下一阶段接入版本化 JSON 导出与系统分享面板。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
            .navigationTitle("导出")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

private struct ImportPlaceholderView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 44))
                    .foregroundStyle(.secondary)
                Text("导入会话 JSON")
                    .font(.headline)
                Text("骨架阶段：下一阶段接入文件选择器与 schema 版本校验。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
            .navigationTitle("导入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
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
