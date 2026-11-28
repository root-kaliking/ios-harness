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

    /// 工具列表在工具调用阶段接入；此处先空数组，保证接口预留。
    private let tools: [ToolDefinition] = []

    var body: some View {
        VStack(spacing: 0) {
            messageList
            Divider()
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
        .onChange(of: viewModel.errorMessage) { _, newValue in
            showError = newValue != nil
        }
    }

    private var messageList: some View {
        ScrollView {
            LazyVStack(spacing: 16) {
                ForEach(viewModel.messages) { message in
                    MessageBubble(message: message, isStreaming: viewModel.isGenerating && viewModel.messages.last?.id == message.id)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .scrollDismissesKeyboard(.interactively)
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

/// 单条消息气泡。用户消息右对齐填充强调色，AI 消息左对齐用 Markdown 渲染。
private struct MessageBubble: View {
    let message: ChatMessage
    let isStreaming: Bool

    var body: some View {
        HStack(alignment: .top) {
            if message.role == .user { Spacer(minLength: 48) }

            VStack(alignment: message.role == .user ? .trailing : .leading, spacing: 4) {
                content
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(bubbleBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 16))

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
