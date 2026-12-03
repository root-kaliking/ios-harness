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
    @State private var segment: Segment = .installed

    private enum Segment: String, CaseIterable, Identifiable {
        case installed = "已安装"
        case online = "在线"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("插件分类", selection: $segment) {
                ForEach(Segment.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            switch segment {
            case .installed: installedList
            case .online: onlineList
            }
        }
        .navigationTitle("插件")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private var installedList: some View {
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

    // MARK: - 在线插件市场

    @ViewBuilder
    private var onlineList: some View {
        List {
            Section {
                HStack {
                    Image(systemName: "cloud")
                        .foregroundStyle(Color.accentColor)
                    Text(appState.pluginIndexSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if appState.isRefreshingPluginIndex {
                        ProgressView()
                    } else {
                        Button {
                            Task { await appState.refreshPluginIndexIfNeeded(force: true) }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                }
            } footer: {
                Text("索引来自官方仓库，随 App 版本发布；内嵌完整清单，安装前请核对能力声明。")
            }

            if appState.pluginIndex.isEmpty {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: "square.stack.3d.up.slash")
                            .font(.system(size: 36))
                            .foregroundStyle(.secondary)
                        Text(appState.isRefreshingPluginIndex ? "正在获取在线插件…" : "暂无在线插件")
                            .font(.headline)
                        if !appState.isRefreshingPluginIndex {
                            Button("重新加载") {
                                Task { await appState.refreshPluginIndexIfNeeded(force: true) }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                }
            } else {
                ForEach(appState.pluginIndex) { entry in
                    OnlinePluginRow(entry: entry)
                }
            }
        }
        .refreshable {
            await appState.refreshPluginIndexIfNeeded(force: true)
        }
    }
}

/// 在线插件行：展示市场元数据、能力声明与一键安装。
private struct OnlinePluginRow: View {
    @EnvironmentObject private var appState: AppState
    let entry: PluginIndexEntry

    private var isInstalled: Bool { appState.hasPlugin(id: entry.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: entry.featured ? "star.fill" : "puzzlepiece.extension")
                    .foregroundStyle(entry.featured ? .orange : Color.accentColor)
                Text(entry.manifest.name)
                    .font(.headline)
                Text(entry.manifest.version)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                if isInstalled {
                    Label("已安装", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                } else {
                    Button("安装") { install() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
            }
            if let category = entry.category, !category.isEmpty {
                Text(category)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text(entry.manifest.pluginDescription)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                ForEach(entry.manifest.effectiveCapabilities) { capability in
                    Text(capability.title)
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.12))
                        .clipShape(Capsule())
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func install() {
        let installed = appState.installPluginFromIndex(entry)
        appState.pluginInstallMessage = "已安装在线插件「\(installed.manifest.name)」"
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
                HStack(spacing: 4) {
                    if plugin.containsScriptTool {
                        Image(systemName: plugin.scriptAuthorized ? "chevron.left.forwardslash.chevron.right" : "lock")
                            .font(.caption2)
                            .foregroundStyle(plugin.scriptAuthorized ? .orange : .secondary)
                    }
                    Text("\(plugin.source.title) · \(plugin.manifest.effectiveCapabilities.map(\.title).joined(separator: "、"))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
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
    @State private var showScriptAuthConfirm = false
    @State private var pendingPermission: PluginPermission?
    @State private var showPermissionConfirm = false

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
        .alert("授权脚本执行？", isPresented: $showScriptAuthConfirm) {
            Button("取消", role: .cancel) { }
            Button("授权", role: .destructive) {
                appState.setPluginScriptAuthorized(id: pluginID, authorized: true)
            }
        } message: {
            Text("该插件含 JavaScript 或 WASM 代码，授权后将在设备本地沙盒执行。JS 基础桥接仅含日志/时间/UUID/Base64；文件、网络、剪贴板等能力需在下方单独授权。WASM 运行在隔离线性内存中。恶意或死循环代码仍可能占用资源，请仅授权信任来源。")
        }
        .alert("授予此能力？", isPresented: $showPermissionConfirm) {
            Button("取消", role: .cancel) { pendingPermission = nil }
            Button("授予", role: .destructive) {
                if let permission = pendingPermission {
                    appState.setPluginPermission(id: pluginID, permission: permission, granted: true)
                }
                pendingPermission = nil
            }
        } message: {
            Text(pendingPermission?.detail ?? "")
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
                Text("远程调度会向外部地址发起请求；脚本会在本机 JavaScriptCore 沙盒执行。请确认来源可信。")
            }

            // 脚本执行授权：默认关闭，需用户显式开启；覆盖工具脚本 / 钩子脚本 / 上下文脚本。
            if plugin.containsAnyScript {
                Section {
                    Toggle(isOn: Binding(
                        get: { plugin.scriptAuthorized },
                        set: { newValue in
                            if newValue {
                                showScriptAuthConfirm = true
                            } else {
                                appState.setPluginScriptAuthorized(id: pluginID, authorized: false)
                            }
                        }
                    )) {
                        Label("允许执行脚本", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                    .toggleStyle(.switch)
                } header: { Text("脚本执行授权") } footer: {
                    Text(plugin.scriptAuthorized
                         ? "已授权：该插件的脚本会在本机 JavaScriptCore 沙盒中运行。若脚本异常，可随时关闭。"
                         : "默认关闭。脚本能进行本地计算，但无法访问网络、文件或系统 API；仍建议仅授权可信来源，避免死循环脚本占用资源。")
                }
            }

            // P3：能力授权——清单声明的危险权限，默认不授予，逐项确认。
            if !manifest.permissions.isEmpty {
                Section {
                    ForEach(manifest.permissions) { permission in
                        Toggle(isOn: Binding(
                            get: { plugin.hasPermission(permission) },
                            set: { newValue in
                                if newValue {
                                    pendingPermission = permission
                                    showPermissionConfirm = true
                                } else {
                                    appState.setPluginPermission(id: pluginID, permission: permission, granted: false)
                                }
                            }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Label(permission.title, systemImage: permission.icon)
                                Text(permission.detail)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .toggleStyle(.switch)
                    }
                } header: { Text("能力授权") } footer: {
                    Text("这些能力默认关闭。仅当你信任插件来源时再开启；脚本类能力还需先开启上方「允许执行脚本」。")
                }
            }

            // P3：网络白名单域名展示。
            if !manifest.networkDomains.isEmpty {
                Section {
                    ForEach(manifest.networkDomains, id: \.self) { domain in
                        Label(domain, systemImage: "globe")
                            .font(.caption)
                    }
                } header: { Text("网络白名单") } footer: {
                    Text("脚本的网络访问仅能到达这些域名，其他地址会被拒绝。")
                }
            }

            // P3：事件钩子列表。
            if !manifest.hooks.isEmpty {
                Section {
                    ForEach(manifest.hooks) { hook in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Label(hook.event.title, systemImage: "bolt")
                                Spacer()
                                Text(hook.action.kind == .script ? "脚本" : "远程")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            if !hook.hookDescription.isEmpty {
                                Text(hook.hookDescription)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: { Text("事件钩子 \(manifest.hooks.count)") } footer: {
                    Text("钩子在对话的关键节点自动执行：可观察、改写消息或追加系统提示词。脚本钩子需先开启「允许执行脚本」。")
                }
            }

            // P3：上下文提供者列表。
            if !manifest.contextProviders.isEmpty {
                Section {
                    ForEach(manifest.contextProviders) { provider in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("@\(provider.trigger)")
                                    .font(.body)
                                    .foregroundStyle(Color.teal)
                                Spacer()
                                Text(provider.source == .script ? "脚本" : provider.source == .remote ? "远程" : "本地")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Text(provider.providerDescription.isEmpty ? provider.title : provider.providerDescription)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: { Text("上下文提供者 \(manifest.contextProviders.count)") } footer: {
                    Text("在对话框输入 @ 即可选择插入其动态内容。")
                }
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
                                    .foregroundStyle(tool.source == .script ? .orange : tool.source == .mcp ? .teal : tool.source == .wasm ? .indigo : .secondary)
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

            // P4：可复用服务列表。
            if !manifest.services.isEmpty {
                Section {
                    ForEach(manifest.services) { service in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(service.name)
                                    .font(.body)
                                    .foregroundStyle(Color.indigo)
                                Spacer()
                                Text(service.source == .script ? "脚本" : service.source == .remote ? "远程" : "本地")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Text(service.serviceDescription.isEmpty ? "可被其他插件脚本通过 ish.service.call 调用" : service.serviceDescription)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: { Text("可复用服务 \(manifest.services.count)") } footer: {
                    Text("这些服务可被其他插件的脚本调用，实现插件间能力组合。脚本类服务需先开启「允许执行脚本」。")
                }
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

/// 会话级插件作用域：为当前会话单独开关已安装插件，不影响其他会话。
/// 由 ChatView 的工具栏菜单弹出。internal 可见，供 ChatView.swift 使用。
struct SessionPluginScopeView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    let sessionID: UUID

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("这里的开关只影响当前会话。关闭后，该插件贡献的工具、快捷指令与提示词片段将不再注入本会话的对话；其他会话不受影响。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section {
                    if appState.installedPlugins.isEmpty {
                        Text("尚未安装插件")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(appState.installedPlugins) { plugin in
                            HStack(spacing: 10) {
                                Image(systemName: "puzzlepiece.extension.fill")
                                    .foregroundStyle(plugin.isEnabled ? Color.accentColor : .secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(plugin.manifest.name)
                                        .font(.body)
                                    Text(plugin.isEnabled ? "全局已启用" : "全局已停用")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { appState.isPlugin(plugin.manifest.id, enabledIn: sessionID) },
                                    set: { appState.setPlugin(plugin.manifest.id, enabledIn: sessionID, enabled: $0) }
                                ))
                                .labelsHidden()
                                .disabled(!plugin.isEnabled)
                            }
                        }
                    }
                } header: { Text("本会话插件 \(appState.installedPlugins.count)") } footer: {
                    Text("全局停用的插件在所有会话都不可用，此处无法单独开启。")
                }
            }
            .navigationTitle("本会话插件")
            .navigationBarTitleDisplayMode(.inline)
            .ishToolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
