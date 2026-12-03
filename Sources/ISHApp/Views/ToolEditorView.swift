//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI

/// 工具定义编辑页：工具列表、新增/编辑、开关。
/// 风险提示：远程调度工具会向外部主机发起请求，需明确提示用户。
struct ToolEditorView: View {
    @EnvironmentObject private var appState: AppState
    @State private var editing: ToolDefinition?
    @State private var segment: Segment = .plugins

    private enum Segment: String, CaseIterable, Identifiable {
        case plugins = "插件"
        case tools = "工具"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("分类", selection: $segment) {
                ForEach(Segment.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            if segment == .plugins {
                PluginListView()
            } else {
                toolList
            }
        }
        .navigationTitle("工具与插件")
        .sheet(item: $editing) { tool in
            NavigationStack {
                ToolDraftView(draft: tool) { saved in
                    appState.upsertTool(saved)
                    editing = nil
                }
            }
        }
    }

    private var toolList: some View {
        List {
            Section {
                ForEach(appState.tools.indices, id: \.self) { index in
                    let tool = appState.tools[index]
                    NavigationLink {
                        ToolDetailView(tool: Binding(
                            get: { appState.tools[index] },
                            set: { appState.upsertTool($0) }
                        ))
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(tool.name.isEmpty ? "未命名工具" : tool.name)
                                    .font(.body)
                                Text(tool.source.title)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { appState.tools[index].isEnabled },
                                set: { var updated = tool; updated.isEnabled = $0; appState.upsertTool(updated) }
                            ))
                            .labelsHidden()
                        }
                    }
                }
                .onDelete { offsets in
                    offsets.sorted().reversed().forEach { appState.removeTool(id: appState.tools[$0].id) }
                }
            } header: { Text("工具列表") } footer: {
                Label("远程调度工具会向外部主机发起请求，请仅在你信任的环境启用。",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.caption)
            }

            Section {
                Button {
                    editing = ToolDefinition()
                } label: {
                    Label("新增工具", systemImage: "plus.circle")
                }
            }
        }
    }
}

/// 新增工具的草稿表单：独立 state，保存时写回列表。
private struct ToolDraftView: View {
    @State private var draft: ToolDefinition
    @Environment(\.dismiss) private var dismiss
    let onSave: (ToolDefinition) -> Void

    init(draft: ToolDefinition, onSave: @escaping (ToolDefinition) -> Void) {
        _draft = State(initialValue: draft)
        self.onSave = onSave
    }

    private var isValid: Bool {
        guard !draft.name.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        if draft.source == .remote || draft.source == .mcp {
            let endpoint = draft.remoteEndpoint.trimmingCharacters(in: .whitespaces).lowercased()
            guard endpoint.hasPrefix("http://") || endpoint.hasPrefix("https://") else { return false }
            if draft.source == .mcp {
                return !draft.mcpToolName.trimmingCharacters(in: .whitespaces).isEmpty
            }
            return true
        }
        if draft.source == .wasm {
            return !draft.wasmBase64.trimmingCharacters(in: .whitespaces).isEmpty
        }
        return true
    }

    var body: some View {
        ToolDetailView(tool: $draft)
            .navigationTitle("新增工具")
            .ishToolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        onSave(draft)
                    }
                    .disabled(!isValid)
                }
            }
    }
}

/// 工具详情/编辑表单：名称、描述、来源、JSON Schema 入参，远程工具另有调度配置。
private struct ToolDetailView: View {
    @Binding var tool: ToolDefinition

    var body: some View {
        Form {
            Section {
                TextField("工具名称", text: $tool.name)
                    .textInputAutocapitalization(.never)
                TextField("描述", text: $tool.toolDescription, axis: .vertical)
                    .lineLimit(2...4)
                Picker("来源", selection: $tool.source) {
                    ForEach(ToolSource.allCases) { source in
                        Text(source.title).tag(source)
                    }
                }
                Toggle("启用", isOn: $tool.isEnabled)
            } header: { Text("基本信息") }

            Section {
                TextEditor(text: $tool.parametersSchema)
                    .font(.system(.caption, design: .monospaced))
                    .frame(minHeight: 120)
                    .textInputAutocapitalization(.never)
            } header: { Text("入参 JSON Schema") } footer: {
                Text("描述工具入参的标准 JSON Schema；模型据此生成调用参数。")
            }

            if tool.source == .remote {
                Section {
                    TextField("HTTP 地址（https://…）", text: $tool.remoteEndpoint)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                    Picker("方法", selection: $tool.remoteMethod) {
                        ForEach(ToolHTTPMethod.allCases) { method in
                            Text(method.title).tag(method)
                        }
                    }
                    Stepper("超时 \(Int(tool.remoteTimeout)) 秒", value: $tool.remoteTimeout, in: 5...300, step: 5)
                } header: { Text("远程调度") } footer: {
                    Text("请求体为 {\"arguments\": …}；GET 时参数附加到 URL query。")
                }

                Section {
                    ForEach(Array(tool.remoteHeaders.keys.sorted()), id: \.self) { key in
                        HStack {
                            Text(key)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            TextField("值", text: Binding(
                                get: { tool.remoteHeaders[key] ?? "" },
                                set: { tool.remoteHeaders[key] = $0 }
                            ))
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 160)
                        }
                    }
                    Button {
                        addHeader()
                    } label: {
                        Label("添加请求头", systemImage: "plus")
                    }
                } header: { Text("自定义请求头") }

                Section {
                    Label("风险提示：远程工具会向上述地址发起 HTTP 请求并携带模型生成的参数。请仅配置你信任的主机，切勿指向可控执行命令的公开服务。执行结果会显示在对话中供审阅。",
                          systemImage: "exclamationmark.shield")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            if tool.source == .script {
                Section {
                    TextEditor(text: $tool.scriptCode)
                        .font(.system(.caption, design: .monospaced))
                        .frame(minHeight: 180)
                        .textInputAutocapitalization(.never)
                    Stepper("超时 \(Int(tool.scriptTimeout)) 秒", value: $tool.scriptTimeout, in: 1...60, step: 1)
                } header: { Text("脚本代码") } footer: {
                    Text("定义全局函数 run(args)，args 为模型生成的参数对象；返回值（字符串或对象）回填给模型。可调用 ish.log/now/uuid/base64Encode/base64Decode。上限 64 KB。")
                }

                Section {
                    Label("脚本在本机 JavaScriptCore 沙盒执行，无法访问网络、文件或系统 API。但死循环脚本会占用后台线程至超时（默认 5 秒）。请仅运行你编写或信任的脚本。",
                          systemImage: "exclamationmark.shield")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } header: { Text("脚本说明") }
            }

            if tool.source == .mcp {
                Section {
                    TextField("MCP Server 地址（https://…）", text: $tool.remoteEndpoint)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                    TextField("远端工具名", text: $tool.mcpToolName)
                        .textInputAutocapitalization(.never)
                    Stepper("超时 \(Int(tool.remoteTimeout)) 秒", value: $tool.remoteTimeout, in: 5...300, step: 5)
                } header: { Text("MCP 工具") } footer: {
                    Text("通过 JSON-RPC 2.0 的 tools/call 调用外部 MCP Server。请求头可在下方配置（用于 Authorization 等）。")
                }

                Section {
                    ForEach(Array(tool.remoteHeaders.keys.sorted()), id: \.self) { key in
                        HStack {
                            Text(key).font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            TextField("值", text: Binding(
                                get: { tool.remoteHeaders[key] ?? "" },
                                set: { tool.remoteHeaders[key] = $0 }
                            ))
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 160)
                        }
                    }
                    Button { addHeader() } label: { Label("添加请求头", systemImage: "plus") }
                } header: { Text("自定义请求头") }
            }

            if tool.source == .wasm {
                Section {
                    TextEditor(text: $tool.wasmBase64)
                        .font(.system(.caption, design: .monospaced))
                        .frame(minHeight: 140)
                        .textInputAutocapitalization(.never)
                    TextField("导出函数名", text: $tool.wasmExportName)
                        .textInputAutocapitalization(.never)
                } header: { Text("WASM 模块") } footer: {
                    Text("粘贴 .wasm 文件的 base64。模块须导出 memory 与目标函数，函数签名 (ptr:i32, len:i32)->i64，返回值高 32 位为结果指针、低 32 位为长度。上限 8 MB。通常由插件清单提供，不建议手动粘贴。")
                }

                Section {
                    Label("WASM 在隔离的线性内存中执行，无文件/网络能力。宿主仅提供可选的日志桥接 env.log(ptr,len)。执行无法中断，超时仅停止等待。请仅运行信任来源的模块。",
                          systemImage: "exclamationmark.shield")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } header: { Text("沙箱说明") }
            }
        }
        .navigationTitle("工具详情")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func addHeader() {
        let base = "X-Custom-Header"
        var name = base
        var index = 1
        while tool.remoteHeaders[name] != nil {
            name = "\(base)-\(index)"
            index += 1
        }
        tool.remoteHeaders[name] = ""
    }
}

extension ToolDefinition {
    /// 首次启动的种子工具。本地工具名与 ToolExecutor 的内置实现严格对应。
    static let sampleData: [ToolDefinition] = [
        ToolDefinition(
            name: "get_current_time",
            toolDescription: "获取当前时间（ISO 8601）。可选参数 timezone 文本仅作标注。",
            parametersSchema: "{\"type\":\"object\",\"properties\":{\"timezone\":{\"type\":\"string\",\"description\":\"时区标注\"}}}"
        ),
        ToolDefinition(
            name: "echo",
            toolDescription: "回显传入的 text 字段，用于验证工具调用链路是否通畅。",
            parametersSchema: "{\"type\":\"object\",\"properties\":{\"text\":{\"type\":\"string\"}},\"required\":[\"text\"]}"
        ),
        ToolDefinition(
            name: "remote_exec",
            toolDescription: "在远程主机执行命令（需自行配置可信 endpoint）。",
            source: .remote,
            parametersSchema: "{\"type\":\"object\",\"properties\":{\"command\":{\"type\":\"string\"}},\"required\":[\"command\"]}",
            remoteEndpoint: ""
        )
    ]
}

#Preview {
    NavigationStack {
        ToolEditorView()
            .environmentObject(AppState())
    }
}
