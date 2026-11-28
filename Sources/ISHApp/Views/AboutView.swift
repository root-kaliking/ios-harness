//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI

/// 关于项目页：项目声明、能力清单、MIT 许可证、开源地址。
struct AboutView: View {
    private let repoURL = URL(string: "https://github.com/root-kaliking/ios-harness")

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                header
                declaration
                features
                license
            }
            .padding()
        }
        .navigationTitle("关于 ISH")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var header: some View {
        VStack(spacing: 12) {
            Image(systemName: "terminal.fill")
                .font(.system(size: 56))
                .foregroundStyle(Color.accentColor)
            Text("ISH · ios-harness")
                .font(.title2.weight(.bold))
            Text("独立原生 iOS AI Agent 客户端")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text("版本 0.1.0 · iOS 16+")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(.top, 8)
    }

    private var declaration: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("项目声明", systemImage: "info.circle")
                .font(.headline)
            Text("ISH 是完全独立、使用 SwiftUI 原生开发的 iOS AI Agent 客户端。与 DeepSeek Harness（DSH）、DeepSeek 没有任何从属关系，不是 DSH 的 iOS 移植版本，也未复用其内部实现。仅在产品体验上对标，面向开发者与极客群体。")
                .font(.body)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    private var features: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("核心能力", systemImage: "sparkles")
                .font(.headline)
            ForEach(["BYOK 自定义大模型接入", "工具调用", "远程主机调度", "会话持久化", "会话导入导出"], id: \.self) { item in
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text(item)
                        .font(.body)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    private var license: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("开源许可", systemImage: "doc.text")
                .font(.headline)
            Text("MIT License")
                .font(.body.weight(.medium))
            Text("Copyright (c) 2026 ISH Contributors")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let url = repoURL {
                Link("GitHub 仓库", destination: url)
                    .font(.body)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}

#Preview {
    NavigationStack {
        AboutView()
    }
}
