//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI
import MarkdownUI

/// 对话详情页：消息气泡、Markdown 渲染、流式打字、撤销/重新生成、自适应输入框。
/// 网络与流式逻辑由 ChatViewModel 驱动，本页只负责展示与交互。
struct ChatView: View {
    let sessionID: UUID
    @ObservedObject var viewModel: ChatViewModel
    @EnvironmentObject private var appState: AppState

    @State private var inputText = ""
    @State private var showError = false
    @FocusState private var isInputFocused: Bool

    /// 只把已启用的工具交给模型，避免把关闭的工具暴露给 function calling。
    private var tools: [ToolDefinition] { appState.tools.filter { $0.isEnabled } }

    var body: some View {
        VStack(spacing: 0) {
            messageList
            Divider()
            if let toolName = viewModel.activeToolName {
                toolActivityBanner(toolName)
            }
            inputBar
        }
        .navigationTitle("对话")
        .navigationBarTitleDisplayMode(.inline)
        .ishToolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        viewModel.regenerate(tools: tools)
                    } label: {
                        Label("重新生成", systemImage: "arrow.clockwise")
                    }
                    .disabled(viewModel.isGenerating || viewModel.messages.isEmpty)
                    Button(role: .destructive) {
                        viewModel.undoLast()
                    } label: {
                        Label("撤销上一条", systemImage: "arrow.uturn.backward")
                    }
                    .disabled(viewModel.messages.isEmpty)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .alert("请求失败", isPresented: $showError) {
            Button("好的", role: .cancel) { }
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
        .onChange(of: viewModel.errorMessage) { newValue in
            showError = newValue != nil
        }
    }

    private var messageList: some View {
        ScrollView {
            LazyVStack(spacing: 16) {
                ForEach(viewModel.messages) { message in
                    MessageBubble(
                        message: message,
                        isStreaming: viewModel.isGenerating && viewModel.messages.last?.id == message.id
                    )
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    /// 工具执行期间的提示条：明确告诉用户正在调用哪个工具（含远程调度风险提示）。
    private func toolActivityBanner(_ toolName: String) -> some View {
        HStack(spacing: 8) {
            ProgressView()
            Text("正在调用工具：\(toolName)")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.1))
    }

    private var inputBar: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(PromptTemplate.builtIns) { template in
                        Button {
                            applyTemplate(template)
                        } label: {
                            Text(template.title)
                                .font(.caption)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Color.accentColor.opacity(0.1))
                                .foregroundStyle(Color.accentColor)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack(alignment: .bottom, spacing: 12) {
                TextField("输入消息…", text: $inputText, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...6)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Color(uiColor: .secondarySystemBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                    .focused($isInputFocused)

                if viewModel.isGenerating {
                    Button {
                        viewModel.stopGenerating()
                    } label: {
                        Image(systemName: "stop.circle.fill")
                            .font(.title2)
                            .foregroundStyle(.red)
                    }
                    .accessibilityLabel("停止生成")
                    .frame(minWidth: 44, minHeight: 44)
                } else {
                    Button {
                        send()
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.title2)
                    }
                    .disabled(inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("发送")
                    .frame(minWidth: 44, minHeight: 44)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(uiColor: .systemBackground))
    }

    private func send() {
        let text = inputText
        inputText = ""
        viewModel.send(text, tools: tools)
        isInputFocused = false
    }

    private func applyTemplate(_ template: PromptTemplate) {
        inputText = template.content
        isInputFocused = true
    }
}

/// 单条消息气泡。用户消息右对齐填充强调色，AI 消息左对齐用 Markdown 渲染；
/// tool 消息以系统卡片样式展示工具名与执行结果。
private struct MessageBubble: View {
    let message: ChatMessage
    let isStreaming: Bool

    var body: some View {
        HStack(alignment: .top) {
            if message.role == .user { Spacer(minLength: 48) }

            VStack(alignment: message.role == .user ? .trailing : .leading, spacing: 4) {
                if message.role == .tool {
                    toolCard
                } else {
                    content
                        .textSelection(.enabled)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(bubbleBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                }

                HStack(spacing: 6) {
                    Text(message.createdAt, style: .time)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    if isStreaming {
                        ProgressView()
                            .scaleEffect(0.6)
                    }
                }
            }

            if message.role != .user { Spacer(minLength: 48) }
        }
    }

    /// 工具结果卡片。展示工具名、状态与返回内容，供用户审阅远程调度结果。
    private var toolCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label {
                Text(message.toolName ?? "工具")
                    .font(.caption.weight(.semibold))
            } icon: {
                Image(systemName: "wrench.and.screwdriver")
            }
            .foregroundStyle(.orange)

            Text(message.content)
                .font(.footnote.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(uiColor: .tertiarySystemBackground))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder
    private var content: some View {
        switch message.role {
        case .assistant:
            if message.content.isEmpty && isStreaming {
                HStack(spacing: 4) {
                    ForEach(0..<3, id: \.self) { i in
                        Circle()
                            .fill(.secondary)
                            .frame(width: 6, height: 6)
                            .opacity(isStreaming ? 1 : 0.4)
                    }
                }
                .frame(height: 20)
            } else {
                Markdown(message.content)
                    .markdownTheme(.gitHub)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .user:
            Text(message.content)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .trailing)
        default:
            Text(message.content)
        }
    }

    private var bubbleBackground: some View {
        Group {
            if message.role == .user {
                Color.accentColor
            } else {
                Color(uiColor: .secondarySystemBackground)
            }
        }
    }
}

#Preview {
    NavigationStack {
        ChatView(
            sessionID: UUID(),
            viewModel: ChatViewModel(
                messages: [
                    ChatMessage(role: .user, content: "你好"),
                    ChatMessage(role: .assistant, content: "你好！有什么可以帮你？")
                ],
                appState: AppState()
            )
        )
        .environmentObject(AppState())
    }
}
