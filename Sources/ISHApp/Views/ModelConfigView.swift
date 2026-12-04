//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI

/// 模型配置页：多预设的新增/切换/编辑，API 地址、模型名、协议、超时、请求头、密钥引用。
struct ModelConfigView: View {
    @EnvironmentObject private var appState: AppState
    @State private var editing: ModelPreset?
    @State private var keyNames: [String] = KeychainStore.allKeys()

    private var selectedID: UUID? { appState.selectedPresetID }

    var body: some View {
        List {
            Section {
                ForEach(appState.presets) { preset in
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(preset.name)
                                .font(.body.weight(.medium))
                            Text("\(preset.apiProtocol.title) · \(preset.modelName)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if selectedID == preset.id {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { appState.selectedPresetID = preset.id }
                    .swipeActions(edge: .trailing) {
                        Button {
                            editing = preset
                        } label: {
                            Label("编辑", systemImage: "pencil")
                        }
                        .tint(.blue)
                    }
                }
                .onDelete { offsets in
                    let ids = offsets.compactMap { appState.presets.indices.contains($0) ? appState.presets[$0].id : nil }
                    ids.forEach { appState.removePreset(id: $0) }
                }
            } header: { Text("模型预设") } footer: {
                Text("点击预设切换当前使用的模型。左滑可编辑或删除。")
            }

            Section {
                if let current = appState.activePreset {
                    LabeledContent("API 地址", value: current.baseURL.isEmpty ? "未配置" : current.baseURL)
                    LabeledContent("模型名称", value: current.modelName.isEmpty ? "未配置" : current.modelName)
                    LabeledContent("协议", value: current.apiProtocol.title)
                    LabeledContent("连接超时", value: "\(Int(current.connectTimeout)) 秒")
                    LabeledContent("读取超时", value: "\(Int(current.readTimeout)) 秒")
                    LabeledContent("上下文窗口", value: "\(current.contextWindowTokens / 1000)k token")
                    LabeledContent("API 密钥", value: current.keychainKey.map { "已配置（\($0)）" } ?? "未配置")
                    if !current.customHeaders.isEmpty {
                        LabeledContent("自定义请求头", value: "\(current.customHeaders.count) 项")
                    }
                } else {
                    Text("未选择预设").foregroundStyle(.secondary)
                }
            } header: { Text("当前预设详情") }

            Section {
                Button {
                    editing = ModelPreset()
                } label: {
                    Label("新增模型预设", systemImage: "plus.circle")
                }
            }
        }
        .navigationTitle("模型配置")
        .onAppear { keyNames = KeychainStore.allKeys() }
        .sheet(item: $editing) { preset in
            NavigationStack {
                ModelPresetEditView(preset: preset, keyNames: keyNames) { saved in
                    appState.upsertPreset(saved)
                    editing = nil
                }
            }
        }
    }
}

/// 预设编辑表单：非空校验、密钥引用选择、自定义请求头键值对编辑。
private struct ModelPresetEditView: View {
    @State private var draft: ModelPreset
    @Environment(\.dismiss) private var dismiss
    let keyNames: [String]
    let onSave: (ModelPreset) -> Void

    init(preset: ModelPreset, keyNames: [String], onSave: @escaping (ModelPreset) -> Void) {
        _draft = State(initialValue: preset)
        self.keyNames = keyNames
        self.onSave = onSave
    }

    private var isValid: Bool {
        !draft.name.trimmingCharacters(in: .whitespaces).isEmpty
            && !draft.baseURL.trimmingCharacters(in: .whitespaces).isEmpty
            && !draft.modelName.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        Form {
            Section {
                TextField("预设名称", text: $draft.name)
                    .textInputAutocapitalization(.never)
                Picker("协议", selection: $draft.apiProtocol) {
                    ForEach(APIProtocol.allCases) { proto in
                        Text(proto.title).tag(proto)
                    }
                }
            } header: { Text("基本信息") }

            Section {
                TextField("API 地址", text: $draft.baseURL)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                TextField("模型名称", text: $draft.modelName)
                    .textInputAutocapitalization(.never)
            } header: { Text("服务配置") } footer: {
                Text("填 base URL（如 .../v1）或完整 endpoint 均可，应用会按协议自动补全。OpenAI 兼容补 /chat/completions，Anthropic 补 /messages。")
            }

            Section {
                Picker("API 密钥", selection: $draft.keychainKey) {
                    Text("未配置").tag(nil as String?)
                    ForEach(keyNames, id: \.self) { name in
                        Text(name).tag(name as String?)
                    }
                }
                if keyNames.isEmpty {
                    Text("请先在「设置 → 密钥管理」添加密钥。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: { Text("密钥") }

            Section {
                Stepper("连接超时 \(Int(draft.connectTimeout))", value: $draft.connectTimeout, in: 1...60)
                Stepper("读取超时 \(Int(draft.readTimeout))", value: $draft.readTimeout, in: 10...600, step: 10)
            } header: { Text("超时（秒）") }

            Section {
                Stepper("上下文窗口 \(draft.contextWindowTokens / 1000)k token",
                        value: $draft.contextWindowTokens, in: 8_000...1_000_000, step: 8_000)
            } header: { Text("上下文") } footer: {
                Text("模型可接受的最大 token 数，用于触发裁剪。请按模型实际窗口填写。")
            }

            Section {
                ForEach(Array(draft.customHeaders.keys.sorted()), id: \.self) { key in
                    HStack {
                        Text(key)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        TextField("值", text: Binding(
                            get: { draft.customHeaders[key] ?? "" },
                            set: { draft.customHeaders[key] = $0 }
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
            } header: { Text("自定义请求头") } footer: {
                Text("Content-Type / Authorization / x-api-key 等保留字段不可覆盖。")
            }
        }
        .navigationTitle("编辑预设")
        .navigationBarTitleDisplayMode(.inline)
        .ishToolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    onSave(draft)
                    dismiss()
                }
                .disabled(!isValid)
            }
        }
    }

    private func addHeader() {
        let base = "X-Custom-Header"
        var name = base
        var index = 1
        while draft.customHeaders[name] != nil {
            name = "\(base)-\(index)"
            index += 1
        }
        draft.customHeaders[name] = ""
    }
}

#Preview {
    NavigationStack {
        ModelConfigView()
            .environmentObject(AppState())
    }
}
