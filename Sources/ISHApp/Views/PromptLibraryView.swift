//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI

/// 提示词库：管理输入框快捷模板。内置模板可编辑但不可删除，用户可新增自定义模板。
struct PromptLibraryView: View {
    @EnvironmentObject private var appState: AppState
    @State private var editing: PromptTemplate?
    @State private var showEditor = false

    var body: some View {
        List {
            Section {
                ForEach(appState.promptTemplates) { template in
                    Button {
                        editing = template
                        showEditor = true
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(template.title)
                                    .foregroundStyle(.primary)
                                Text(template.content)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Spacer()
                            if template.isBuiltIn {
                                Text("内置")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.secondary.opacity(0.12))
                                    .clipShape(Capsule())
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
                .onDelete(perform: delete)
            } header: {
                Text("快捷模板")
            } footer: {
                Text("模板点击后会填入输入框。内置模板可编辑内容，删除后可用「恢复内置」找回。")
            }

            Section {
                Button {
                    appState.restoreBuiltInTemplates()
                } label: {
                    Label("恢复内置模板", systemImage: "arrow.counterclockwise")
                        .foregroundStyle(.primary)
                }
            }
        }
        .navigationTitle("提示词库")
        .navigationBarTitleDisplayMode(.inline)
        .ishToolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    editing = PromptTemplate(title: "", content: "")
                    showEditor = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("新增模板")
            }
        }
        .sheet(isPresented: $showEditor) {
            if let template = editing {
                NavigationStack {
                    PromptEditorView(template: template) { saved in
                        appState.upsertPromptTemplate(saved)
                    }
                }
            }
        }
    }

    private func delete(at offsets: IndexSet) {
        let ids = offsets.compactMap { appState.promptTemplates[$0].id }
        // 内置模板不允许删除：过滤掉
        for id in ids {
            if let template = appState.promptTemplates.first(where: { $0.id == id }), !template.isBuiltIn {
                appState.removePromptTemplate(id: id)
            }
        }
    }
}

/// 单个模板编辑表单。
private struct PromptEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: PromptTemplate
    let onSave: (PromptTemplate) -> Void

    init(template: PromptTemplate, onSave: @escaping (PromptTemplate) -> Void) {
        _draft = State(initialValue: template)
        self.onSave = onSave
    }

    private var isValid: Bool {
        !draft.title.trimmingCharacters(in: .whitespaces).isEmpty
            && !draft.content.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        Form {
            Section {
                TextField("名称", text: $draft.title)
                TextEditor(text: $draft.content)
                    .frame(minHeight: 140)
            } header: {
                Text("模板内容")
            } footer: {
                Text("点击模板会把内容填入输入框，可在此基础上继续编辑。\(draft.isBuiltIn ? "内置模板不可删除，但可修改内容。" : "")")
            }
        }
        .navigationTitle(draft.title.isEmpty ? "新模板" : "编辑模板")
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
}

#Preview {
    NavigationStack {
        PromptLibraryView()
            .environmentObject(AppState())
    }
}
