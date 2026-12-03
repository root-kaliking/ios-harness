//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI

/// 富工具结果渲染器（P4）：按 type 渲染卡片 / 表格 / 表单。
/// 交互动作（卡片按钮、表单提交）通过 onAction 回调把文本回填到输入框，
/// 由用户确认后发送，避免工具擅自替用户发消息。
struct RichToolResultView: View {
    let content: RichToolContent
    var onAction: (String) -> Void

    var body: some View {
        Group {
            switch content.type {
            case "cards": cardList
            case "table": tableView
            case "form": formView
            default: fallbackText
            }
        }
    }

    // MARK: - 卡片列表

    private var cardList: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title = content.title, !title.isEmpty {
                Text(title).font(.caption.weight(.semibold))
            }
            ForEach(Array((content.cards ?? []).enumerated()), id: \.offset) { _, card in
                VStack(alignment: .leading, spacing: 4) {
                    Text(card.title).font(.footnote.weight(.semibold))
                    if let subtitle = card.subtitle, !subtitle.isEmpty {
                        Text(subtitle).font(.caption2).foregroundStyle(.secondary)
                    }
                    if let body = card.body, !body.isEmpty {
                        Text(body).font(.caption).foregroundStyle(.secondary)
                    }
                    if let label = card.actionLabel, !label.isEmpty,
                       let actionText = card.actionText, !actionText.isEmpty {
                        Button {
                            onAction(actionText)
                        } label: {
                            Text(label).font(.caption2.weight(.semibold))
                                .padding(.horizontal, 10).padding(.vertical, 4)
                                .background(Color.accentColor.opacity(0.15))
                                .foregroundStyle(Color.accentColor)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(Color(uiColor: .secondarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    // MARK: - 表格

    private var tableView: some View {
        GuardLetTable(table: content.table) { table in
            VStack(alignment: .leading, spacing: 6) {
                if let title = content.title, !title.isEmpty {
                    Text(title).font(.caption.weight(.semibold))
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        headerRow(table.headers)
                        ForEach(Array(table.rows.enumerated()), id: \.offset) { _, row in
                            dataRow(row, headers: table.headers)
                        }
                    }
                }
            }
        }
    }

    private func headerRow(_ headers: [String]) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(headers.enumerated()), id: \.offset) { _, cell in
                Text(cell)
                    .font(.caption2.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
                    .background(Color.accentColor.opacity(0.12))
            }
        }
    }

    private func dataRow(_ row: [String], headers: [String]) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(row.enumerated()), id: \.offset) { index, cell in
                Text(cell)
                    .font(.caption2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
                    .background(index % 2 == 0 ? Color.clear : Color.secondary.opacity(0.06))
            }
        }
    }

    // MARK: - 表单

    private var formView: some View {
        FormView(form: content.form, onAction: onAction)
    }

    private var fallbackText: some View {
        Text("（富结果格式无法识别）").font(.caption).foregroundStyle(.secondary)
    }
}

/// 表单视图：把字段值代入 actionTemplate 的 {{key}} 占位符。
private struct FormView: View {
    let form: RichForm
    var onAction: (String) -> Void
    @State private var values: [String: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(form.title).font(.caption.weight(.semibold))
            ForEach(form.fields) { field in
                VStack(alignment: .leading, spacing: 2) {
                    Text(field.label).font(.caption2).foregroundStyle(.secondary)
                    TextField(field.placeholder ?? "", text: binding(for: field))
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                }
            }
            Button {
                onAction(renderedTemplate())
            } label: {
                Text(form.submitLabel ?? "提交")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(Color.accentColor)
                    .foregroundStyle(.white)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .onAppear {
            for field in form.fields where values[field.key] == nil {
                values[field.key] = field.defaultValue ?? ""
            }
        }
    }

    private func binding(for field: RichFormField) -> Binding<String> {
        Binding(
            get: { values[field.key] ?? field.defaultValue ?? "" },
            set: { values[field.key] = $0 }
        )
    }

    private func renderedTemplate() -> String {
        var text = form.actionTemplate
        for (key, value) in values {
            text = text.replacingOccurrences(of: "{{\(key)}}", with: value)
        }
        return text
    }
}

/// 可选内容包裹：table 为 nil 时显示占位。
private struct GuardLetTable<Content: View>: View {
    let table: RichTable?
    @ViewBuilder let content: (RichTable) -> Content

    var body: some View {
        if let table {
            content(table)
        } else {
            Text("（表格数据缺失）").font(.caption).foregroundStyle(.secondary)
        }
    }
}
