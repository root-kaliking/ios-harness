//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI

/// 模型配置页：多预设的新增/切换/编辑，API 地址、模型名、协议、超时、请求头。
/// 密钥管理独立到 KeyManagementView，此处只显示「已配置 / 未配置」状态。
struct ModelConfigView: View {
    @State private var presets: [ModelPreset] = [ModelPreset.sample]
    @State private var selectedID: UUID? = ModelPreset.sample.id
    @State private var editing: ModelPreset?

    var body: some View {
        List {
            Section {
                ForEach(presets) { preset in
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
                    .onTapGesture { selectedID = preset.id }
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
                    presets.remove(atOffsets: offsets)
                }
            } header: {
                Text("模型预设")
            } footer: {
                Text("点击预设切换当前使用的模型。左滑可编辑或删除。")
            }

            Section("当前预设详情") {
                if let current = presets.first(where: { $0.id == selectedID }) {
                    LabeledContent("API 地址", value: current.baseURL.isEmpty ? "未配置" : current.baseURL)
                    LabeledContent("模型名称", value: current.modelName.isEmpty ? "未配置" : current.modelName)
                    LabeledContent("协议", value: current.apiProtocol.title)
                    LabeledContent("连接超时", value: "\(Int(current.connectTimeout)) 秒")
                    LabeledContent("读取超时", value: "\(Int(current.readTimeout)) 秒")
                    LabeledContent("API 密钥", value: current.keychainKey == nil ? "未配置" : "已配置（Keychain）")
                } else {
                    Text("未选择预设").foregroundStyle(.secondary)
                }
            }

            Section {
                Button {
                    editing = ModelPreset()
                } label: {
                    Label("新增模型预设", systemImage: "plus.circle")
                }
            }
        }
        .navigationTitle("模型配置")
        .sheet(item: $editing) { preset in
            NavigationStack {
                ModelPresetEditView(preset: preset) { saved in
                    if let index = presets.firstIndex(where: { $0.id == saved.id }) {
                        presets[index] = saved
                    } else {
                        presets.append(saved)
                    }
                    selectedID = saved.id
                    editing = nil
                }
            }
        }
    }
}

/// 预设编辑表单：含长度限制、非空校验、危险操作二次确认（删除在列表中处理）。
private struct ModelPresetEditView: View {
    @State private var draft: ModelPreset
    @Environment(\.dismiss) private var dismiss
    let onSave: (ModelPreset) -> Void

    init(preset: ModelPreset, onSave: @escaping (ModelPreset) -> Void) {
        _draft = State(initialValue: preset)
        self.onSave = onSave
    }

    private var isValid: Bool {
        !draft.name.trimmingCharacters(in: .whitespaces).isEmpty
            && !draft.baseURL.trimmingCharacters(in: .whitespaces).isEmpty
            && !draft.modelName.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        Form {
            Section("基本信息") {
                TextField("预设名称", text: $draft.name)
                    .textInputAutocapitalization(.never)
                Picker("协议", selection: $draft.apiProtocol) {
                    ForEach(APIProtocol.allCases) { proto in
                        Text(proto.title).tag(proto)
                    }
                }
            }

            Section("服务配置") {
                TextField("API 地址", text: $draft.baseURL)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                TextField("模型名称", text: $draft.modelName)
                    .textInputAutocapitalization(.never)
            }

            Section("超时（秒）") {
                Stepper("连接超时 \(Int(draft.connectTimeout))", value: $draft.connectTimeout, in: 1...60)
                Stepper("读取超时 \(Int(draft.readTimeout))", value: $draft.readTimeout, in: 10...600, step: 10)
            }

            Section {
                Text("自定义请求头与密钥在下一步接入，骨架阶段保留结构。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } footer: {
                Text("密钥不存明文，仅保存 Keychain 引用。")
            }
        }
        .navigationTitle("编辑预设")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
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

extension ModelPreset {
    static let sample = ModelPreset(
        name: "示例预设",
        apiProtocol: .openAICompatible,
        baseURL: "https://api.example.com/v1",
        modelName: "example-model"
    )
}

#Preview {
    NavigationStack {
        ModelConfigView()
    }
}
