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

    var body: some View {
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
            } header: {
                Text("工具列表")
            } header: { Text("基本信息") } footer: {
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
        .navigationTitle("工具")
        .sheet(item: $editing) { tool in
            NavigationStack {
                ToolDraftView(draft: tool) { saved in
                    appState.upsertTool(saved)
                    editing = nil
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
        !draft.name.trimmingCharacters(in: .whitespaces).isEmpty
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

/// 工具详情/编辑表单：名称、描述、来源、JSON Schema 入参。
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
            }

            Section {
                TextEditor(text: $tool.parametersSchema)
                    .font(.system(.caption, design: .monospaced))
                    .frame(minHeight: 120)
                    .textInputAutocapitalization(.never)
            } header: { Text("入参 JSON Schema") } footer: {
                Text("骨架阶段仅做字符串编辑，后续接入 Schema 校验与 function calling 映射。")
            }

            if tool.source == .remote {
                Section {
                    Label("远程工具执行时会向配置的地址发起 HTTP 请求，请确保目标可信。",
                          systemImage: "exclamationmark.shield")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
        .navigationTitle("工具详情")
        .navigationBarTitleDisplayMode(.inline)
    }
}

extension ToolDefinition {
    static let sampleData: [ToolDefinition] = [
        ToolDefinition(name: "get_current_time", toolDescription: "获取当前时间", parametersSchema: "{}"),
        ToolDefinition(name: "remote_exec", toolDescription: "在远程主机执行命令", source: .remote,
                       parametersSchema: "{\"type\":\"object\",\"properties\":{\"command\":{\"type\":\"string\"}}}")
    ]
}

#Preview {
    NavigationStack {
        ToolEditorView()
            .environmentObject(AppState())
    }
}
