//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI
import UIKit
import MarkdownUI

/// 多模型并排对比：同一 prompt 发给多个已配置预设，左右对照输出。
/// 上方可勾选预设、输入 prompt；结果区横向滚动，每列一个模型的流式输出。
struct CompareView: View {
    @EnvironmentObject private var appState: AppState
    @StateObject private var viewModel: CompareViewModel
    @FocusState private var isInputFocused: Bool

    init(appState: AppState) {
        _viewModel = StateObject(wrappedValue: CompareViewModel(appState: appState))
    }

    private var canStart: Bool {
        !viewModel.promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !viewModel.columns.isEmpty
            && !viewModel.isRunning
    }

    var body: some View {
        VStack(spacing: 0) {
            presetPicker
            Divider()
            promptBar
            Divider()
            resultArea
        }
        .navigationTitle("模型对比")
        .navigationBarTitleDisplayMode(.inline)
        .ishToolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if !viewModel.columns.isEmpty && !viewModel.isRunning {
                    Menu {
                        Button(role: .destructive) {
                            withAnimation { viewModel.columns.removeAll() }
                        } label: {
                            Label("清空已选模型", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        }
        .onDisappear { viewModel.cleanup() }
    }

    /// 预设勾选区：横向胶囊，点选切换。
    private var presetPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("选择模型（可多选）", systemImage: "square.stack.3d.up")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("已选 \(viewModel.columns.count)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            if viewModel.presets.isEmpty {
                Text("尚未配置模型预设，请先在「模型」页添加。")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(viewModel.presets) { preset in
                            let selected = viewModel.isSelected(preset.id)
                            Button {
                                viewModel.toggle(preset)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    Text(preset.name)
                                        .lineLimit(1)
                                }
                                .font(.caption)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(selected ? Color.accentColor.opacity(0.15) : Color(uiColor: .secondarySystemBackground))
                                .foregroundStyle(selected ? Color.accentColor : Color.primary)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(viewModel.isRunning)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    /// 输入区：多行 prompt + 开始/停止按钮。
    private var promptBar: some View {
        VStack(spacing: 8) {
            TextField("输入要对比的问题…", text: $viewModel.promptText, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...4)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color(uiColor: .secondarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .focused($isInputFocused)
                .disabled(viewModel.isRunning)

            HStack {
                if viewModel.isRunning {
                    Button {
                        viewModel.stop()
                    } label: {
                        Label("停止", systemImage: "stop.circle.fill")
                            .foregroundStyle(.red)
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    Button {
                        isInputFocused = false
                        viewModel.start()
                    } label: {
                        Label("开始对比 \(viewModel.columns.count) 个模型", systemImage: "arrow.right.circle.fill")
                    }
                    .frame(maxWidth: .infinity)
                    .disabled(!canStart)
                }
            }
            .padding(.vertical, 6)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    /// 结果区：横向滚动，每列一个模型。
    private var resultArea: some View {
        Group {
            if viewModel.columns.isEmpty {
                emptyState
            } else {
                ScrollView(.horizontal, showsIndicators: true) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(viewModel.columns) { column in
                            CompareColumnView(column: column)
                                .frame(width: columnWidth)
                        }
                    }
                    .padding(16)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 列宽：iPad 稍宽，iPhone 约屏宽的 82%，保证能左右滑动对照。
    private var columnWidth: CGFloat {
        UIDevice.current.userInterfaceIdiom == .pad ? 420 : 300
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "rectangle.split.3x1")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text("选择至少两个模型开始对比")
                .font(.headline)
            Text("同一问题并发发送给多个预设，左右滑动对照各自的回答。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}

/// 单个模型的输出列：标题栏（状态/用量）+ Markdown 正文。
private struct CompareColumnView: View {
    let column: CompareColumn

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView(.vertical) {
                if column.text.isEmpty {
                    placeholder
                } else {
                    Markdown(column.text)
                        .markdownTheme(.gitHub)
                        .markdownBlockStyle(\.codeBlock) { configuration in
                            ISHCodeBlockView(configuration: configuration)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .textSelection(.enabled)
                }
            }
        }
        .background(Color(uiColor: .secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(column.modelName.isEmpty ? column.presetName : column.modelName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                statusBadge
            }
            HStack(spacing: 8) {
                Text(column.presetName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                if column.usage.totalTokens > 0 {
                    Text("↑\(column.usage.promptTokens) ↓\(column.usage.completionTokens)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch column.status {
        case .idle:
            EmptyView()
        case .streaming:
            ProgressView()
                .scaleEffect(0.7)
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .failed:
            Image(systemName: "xmark.circle.fill")
                .foregroundStyle(.red)
        case .cancelled:
            Image(systemName: "minus.circle.fill")
                .foregroundStyle(.orange)
        }
    }

    @ViewBuilder
    private var placeholder: some View {
        if let error = column.errorMessage, !error.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding()
        } else if column.status == .streaming {
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { _ in
                    Circle()
                        .fill(.secondary)
                        .frame(width: 6, height: 6)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Text("等待生成…")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

#Preview {
    NavigationStack {
        CompareView(appState: AppState())
            .environmentObject(AppState())
    }
}
