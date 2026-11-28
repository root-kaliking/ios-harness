//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI
import MarkdownUI

/// 对话详情页：消息气泡、Markdown 渲染、流式打字效果、撤销/重新生成、自适应输入框。
/// 骨架阶段用示例消息渲染真实布局，网络与流式逻辑在下一阶段接入。
struct ChatView: View {
    let sessionID: UUID

    @State private var inputText = ""
    @State private var messages: [ChatMessage] = ChatView.sampleMessages
    @State private var isGenerating = false
    @FocusState private var isInputFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            messageList
            Divider()
            inputBar
        }
        .navigationTitle("对话")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        regenerateLast()
                    } label: {
                        Label("重新生成", systemImage: "arrow.clockwise")
                    }
                    .disabled(isGenerating || messages.isEmpty)
                    Button(role: .destructive) {
                        undoLast()
                    } label: {
                        Label("撤销上一条", systemImage: "arrow.uturn.backward")
                    }
                    .disabled(messages.isEmpty)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
    }

    private var messageList: some View {
        ScrollView {
            LazyVStack(spacing: 16) {
                ForEach(messages) { message in
                    MessageBubble(message: message)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var inputBar: some View {
        VStack(spacing: 8) {
            // 快捷指令模板横向条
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

                if isGenerating {
                    Button {
                        isGenerating = false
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
        let text = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        withAnimation {
            messages.append(ChatMessage(role: .user, content: text))
        }
        inputText = ""
        isGenerating = true
        // 下一阶段：调用 ChatService 流式请求，逐 token 追加 assistant 消息
    }

    private func applyTemplate(_ template: PromptTemplate) {
        inputText = template.content
        isInputFocused = true
    }

    private func undoLast() {
        guard !messages.isEmpty else { return }
        withAnimation { messages.removeLast() }
    }

    private func regenerateLast() {
        guard let last = messages.last, last.role == .assistant else { return }
        // 分支式：新回复使用新 branchID，旧回复保留在历史中（持久化阶段落地）
        withAnimation {
            messages.append(ChatMessage(role: .assistant, content: "（重新生成中…）", branchID: UUID()))
        }
        isGenerating = true
    }

    static let sampleMessages: [ChatMessage] = [
        ChatMessage(role: .user, content: "用 SwiftUI 写一个带语法高亮的代码块组件"),
        ChatMessage(role: .assistant, content: """
        可以这样实现一个基础的 Markdown 渲染视图：

        ```swift
        struct CodeBlock: View {
            let code: String
            var body: some View {
                ScrollView(.horizontal) {
                    Text(code)
                        .font(.system(.body, design: .monospaced))
                }
                .padding()
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            }
        }
        ```

        **提示**：实际项目建议使用 MarkdownUI 以获得完整的语法高亮支持。
        """)
    ]
}

/// 单条消息气泡。用户消息右对齐填充强调色，AI 消息左对齐用 Markdown 渲染。
private struct MessageBubble: View {
    let message: ChatMessage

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

                Text(message.createdAt, style: .time)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            if message.role != .user { Spacer(minLength: 48) }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch message.role {
        case .assistant:
            Markdown(message.content)
                .markdownTheme(.gitHub)
                .frame(maxWidth: .infinity, alignment: .leading)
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
        ChatView(sessionID: UUID())
    }
}
