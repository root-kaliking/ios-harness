//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI
import UniformTypeIdentifiers

/// 插件列表：已安装插件的开关、详情、卸载，以及导入入口。
/// 插件贡献的工具/提示词在读取时动态合并，卸载零副作用。
struct PluginListView: View {
    @EnvironmentObject private var appState: AppState
    @State private var showImporter = false
    @State private var showPasteImport = false

    var body: some View {
        List {
            if appState.installedPlugins.isEmpty {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: "puzzlepiece.extension")
                            .font(.system(size: 40))
                            .foregroundStyle(.secondary)
                        Text("还没有插件")
                            .font(.headline)
                        Text("导入 JSON 清单，或用 ish://plugin 链接一键安装。插件为纯声明式配置，不含可执行代码。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                }
            }

            Section {
                ForEach(appState.installedPlugins) { plugin in
                    NavigationLink {
                        PluginDetailView(pluginID: plugin.id)
                    } label: {
                        PluginRow(plugin: plugin)
                    }
                }
            } header: {
                Text("已安装 \(appState.installedPlugins.count) 个插件")
            } footer: {
                Text("插件贡献的工具与快捷指令会自动加入对话；关闭开关即停用其贡献。")
            }

            Section {
                Button {
                    showPasteImport = true
                } label: {
                    Label("从 JSON 文本导入", systemImage: "doc.on.clipboard")
                }
                Button {
                    showImporter = true
                } label: {
                    Label("从文件导入 (.json)", systemImage: "folder")
                }
            } header: { Text("导入插件") } footer: {
                Text("仅导入你信任的插件清单。远程调度工具会向清单声明的地址发起请求。")
            }
        }
        .sheet(isPresented: $showPasteImport) {
            PluginPasteImportView()
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            handleFileImport(result)
        }
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                let installed = try appState.installPluginFromData(data)
                appState.pluginInstallMessage = "已安装插件「\(installed.manifest.name)」"
            } catch {
                appState.pluginInstallMessage = "导入失败：\(error.localizedDescription)"
            }
        case .failure(let error):
            appState.pluginInstallMessage = "导入失败：\(error.localizedDescription)"
        }
    }
}

/// 插件行：图标、名称、版本、来源、能力标签与开关。
private struct PluginRow: View {
    @EnvironmentObject private var appState: AppState
    let plugin: InstalledPlugin

    private var index: Int? {
        appState.installedPlugins.firstIndex { $0.id == plugin.id }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "puzzlepiece.extension.fill")
                .font(.title3)
                .foregroundStyle(plugin.isEnabled ? Color.accentColor : .secondary)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(plugin.manifest.name)
                        .font(.body)
                    Text(plugin.manifest.version)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Text("\(plugin.source.title) · \(plugin.manifest.effectiveCapabilities.map(\.title).joined(separator: "、"))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if let index {
                Toggle("", isOn: Binding(
                    get: { appState.installedPlugins[index].isEnabled },
                    set: { appState.setPluginEnabled(id: plugin.id, enabled: $0) }
                ))
                .labelsHidden()
            }
        }
    }
}

/// 插件详情：说明、能力、贡献的工具与指令、来源，附导出与卸载。
private struct PluginDetailView: View {
    @EnvironmentObject private var appState: AppState
    let pluginID: UUID
    @State private var showExport = false
    @State private var exportURL: URL?

    private var plugin: InstalledPlugin? {
        appState.installedPlugins.first { $0.id == pluginID }
    }

    var body: some View {
        Group {
            if let plugin {
                pluginContent(plugin)
            } else {
                Text("插件已不存在")
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("插件详情")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showExport) {
            if let url = exportURL {
                ShareActivityView(url: url)
            }
        }
    }

    @ViewBuilder
    private func pluginContent(_ plugin: InstalledPlugin) -> some View {
        let manifest = plugin.manifest
        List {
            Section {
                Text(manifest.pluginDescription.isEmpty ? "（无说明）" : manifest.pluginDescription)
                    .font(.body)
                if let author = manifest.author, !author.isEmpty {
                    Label("作者：\(author)", systemImage: "person")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Label("标识：\(manifest.id)", systemImage: "number")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Label("版本 \(manifest.version) · 来源\(plugin.source.title)", systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: { Text("信息") }

            Section {
                ForEach(manifest.effectiveCapabilities) { capability in
                    Label(capability.title, systemImage: "checkmark.circle")
                }
            } header: { Text("能力声明") } footer: {
                Text("远程调度能力会向外部地址发起请求，请确认来源可信。")
            }

            if !manifest.tools.isEmpty {
                Section {
                    ForEach(manifest.tools) { tool in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(tool.name)
                                    .font(.body)
                                Spacer()
                                Text(tool.source.title)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Text(tool.toolDescription)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: { Text("提供的工具 \(manifest.tools.count)") }
            }

            if !manifest.commands.isEmpty {
                Section {
                    ForEach(manifest.commands) { command in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(command.title)
                                .font(.body)
                            Text(command.content)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(3)
                        }
                    }
                } header: { Text("快捷指令 \(manifest.commands.count)") }
            }

            if let snippet = manifest.promptSnippet, !snippet.isEmpty {
                Section {
                    Text(snippet)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: { Text("提示词片段") }
            }

            Section {
                Button {
                    exportPlugin(manifest)
                } label: {
                    Label("导出清单 JSON", systemImage: "square.and.arrow.up")
                }
                if plugin.source != .bundled {
                    Button(role: .destructive) {
                        appState.removePlugin(id: pluginID)
                    } label: {
                        Label("卸载插件", systemImage: "trash")
                    }
                }
            } header: { Text("操作") }
        }
    }

    private func exportPlugin(_ manifest: PluginManifest) {
        guard let data = try? PluginService.exportData(manifest) else { return }
        let fm = FileManager.default
        let url = fm.temporaryDirectory.appendingPathComponent("\(manifest.id).json")
        if (try? data.write(to: url, options: .atomic)) != nil {
            exportURL = url
            showExport = true
        }
    }
}

/// 粘贴 JSON 文本导入插件。
private struct PluginPasteImportView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var jsonText = ""
    @State private var errorMessage: String?

    private var canImport: Bool {
        !jsonText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $jsonText)
                        .font(.system(.caption, design: .monospaced))
                        .frame(minHeight: 220)
                        .textInputAutocapitalization(.never)
                } header: { Text("插件清单 JSON") } footer: {
                    Text("粘贴 ish-plugin 清单。导入前会校验必填字段、工具名唯一性与本地工具可用性。")
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("导入插件")
            .navigationBarTitleDisplayMode(.inline)
            .ishToolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("导入") { doImport() }
                        .disabled(!canImport)
                }
            }
        }
    }

    private func doImport() {
        do {
            let data = jsonText.data(using: .utf8) ?? Data()
            let installed = try appState.installPluginFromData(data)
            appState.pluginInstallMessage = "已安装插件「\(installed.manifest.name)」"
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
