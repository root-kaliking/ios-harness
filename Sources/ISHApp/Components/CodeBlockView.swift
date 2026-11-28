//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI
import UIKit
import MarkdownUI

/// 自定义代码块：顶部显示语言标签与复制按钮，下方横向滚动展示高亮代码。
/// 通过 MarkdownUI 的 markdownBlockStyle(\.codeBlock) 注入，实现「一键复制」。
struct ISHCodeBlockView: View {
    let configuration: CodeBlockConfiguration

    @State private var copied = false

    private var languageLabel: String {
        let raw = configuration.language?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? "CODE" : raw.uppercased()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView(.horizontal, showsIndicators: false) {
                configuration.label
                    .fixedSize(horizontal: false, vertical: true)
                    .relativeLineSpacing(.em(0.225))
                    .markdownTextStyle {
                        FontFamilyVariant(.monospaced)
                        FontSize(.em(0.85))
                    }
                    .padding(12)
            }
        }
        .background(Color(uiColor: .secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
        }
        .markdownMargin(top: 8, bottom: 8)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(languageLabel)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)

            Spacer(minLength: 8)

            Button {
                UIPasteboard.general.string = configuration.content
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    copied = false
                }
            } label: {
                Label(copied ? "已复制" : "复制",
                      systemImage: copied ? "checkmark" : "doc.on.doc")
                    .font(.caption2)
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(.plain)
            .foregroundStyle(copied ? Color.green : Color.accentColor)
            .accessibilityLabel("复制代码")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color(uiColor: .tertiarySystemBackground))
    }
}
