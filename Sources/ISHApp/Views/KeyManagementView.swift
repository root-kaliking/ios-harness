//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI

/// 密钥管理页：密钥只存 Keychain，SwiftData 仅保存引用键名。
/// 骨架阶段展示结构与二次确认，Keychain 读写在持久化阶段接入。
struct KeyManagementView: View {
    @State private var keys: [String] = ["example-provider-key"]
    @State private var newKeyName = ""
    @State private var showAddSheet = false
    @State private var pendingDelete: String?

    var body: some View {
        List {
            Section {
                ForEach(keys, id: \.self) { key in
                    HStack(spacing: 12) {
                        Image(systemName: "key.fill")
                            .foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(key)
                                .font(.body)
                            Text("存储于 Keychain · 加密")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            pendingDelete = key
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            } header: {
                Text("已保存的密钥")
            } footer: {
                Text("密钥使用系统钥匙串加密存储，应用内不保存明文，仅保留引用标识。")
            }

            Section {
                Button {
                    showAddSheet = true
                } label: {
                    Label("添加密钥", systemImage: "plus.circle")
                }
            }
        }
        .navigationTitle("密钥管理")
        .sheet(isPresented: $showAddSheet) {
            AddKeyView { name in
                keys.append(name)
                showAddSheet = false
            }
        }
        .alert("确认删除密钥", isPresented: Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        )) {
            Button("取消", role: .cancel) { pendingDelete = nil }
            Button("删除", role: .destructive) {
                if let key = pendingDelete {
                    keys.removeAll { $0 == key }
                }
                pendingDelete = nil
            }
        } message: {
            Text("删除后引用该密钥的模型预设将无法调用，此操作不可撤销。")
        }
    }
}

/// 新增密钥表单：非空校验、长度限制。
private struct AddKeyView: View {
    @State private var name = ""
    @State private var secret = ""
    @Environment(\.dismiss) private var dismiss
    let onSave: (String) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("密钥信息") {
                    TextField("标识名称", text: $name)
                        .textInputAutocapitalization(.never)
                        .onChange(of: name) { _, newValue in
                            if newValue.count > 40 { name = String(newValue.prefix(40)) }
                        }
                    SecureField("密钥内容", text: $secret)
                        .textInputAutocapitalization(.never)
                }
                Section {
                    Text("密钥内容将写入系统钥匙串，不会出现在会话或导出文件中。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("添加密钥")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        onSave(name.trimmingCharacters(in: .whitespaces))
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || secret.isEmpty)
                }
            }
        }
    }
}

#Preview {
    NavigationStack {
        KeyManagementView()
    }
}
