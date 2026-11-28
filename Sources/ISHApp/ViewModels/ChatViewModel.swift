//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation
import SwiftUI

/// 对话页 ViewModel。管理流式追加、停止生成、撤销与分支式重新生成。
/// 会话列表传入的消息由外部持有，这里通过绑定写回。
@MainActor
final class ChatViewModel: ObservableObject {
    @Published var messages: [ChatMessage]
    @Published var isGenerating = false
    @Published var errorMessage: String?

    private let appState: AppState
    private let service = ChatService()
    private var streamTask: Task<Void, Never>?

    init(messages: [ChatMessage], appState: AppState) {
        self.messages = messages
        self.appState = appState
    }

    /// 发送消息：追加用户消息 + 空 assistant 占位，然后发起流式请求。
    func send(_ text: String, tools: [ToolDefinition]) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isGenerating else { return }

        let userMessage = ChatMessage(role: .user, content: trimmed)
        messages.append(userMessage)

        let assistantID = UUID()
        let assistantMessage = ChatMessage(
            id: assistantID,
            role: .assistant,
            content: "",
            branchID: userMessage.branchID
        )
        messages.append(assistantMessage)
        startStream(assistantID: assistantID, tools: tools)
    }

    /// 停止生成：取消消费任务与底层网络任务，保留已生成的部分内容。
    func stopGenerating() {
        streamTask?.cancel()
        streamTask = nil
        service.cancel()
        isGenerating = false
    }

    /// 撤销：删除最后一轮（assistant 及其之前的用户消息）。
    func undoLast() {
        guard !messages.isEmpty else { return }
        stopGenerating()
        messages.removeLast()
        if let last = messages.last, last.role == .user {
            messages.removeLast()
        }
    }

    /// 分支式重新生成：保留旧回复，用新的 branchID 追加一条回复并重新请求。
    /// 旧回复不删除，数据层保留在历史中，UI 通过 branchID 区分（分支切换后续阶段做）。
    func regenerate(tools: [ToolDefinition]) {
        guard !isGenerating else { return }
        // 找到最后一条 assistant 消息作为要重生的目标
        guard let lastAssistant = messages.last(where: { $0.role == .assistant }) else { return }

        let newID = UUID()
        let branched = ChatMessage(
            id: newID,
            role: .assistant,
            content: "",
            branchID: UUID() // 新分支
        )
        messages.append(branched)
        // 上下文截到被重生 assistant 之前（不含它和它的分支）
        let context = Array(messages.prefix(while: { $0.id != lastAssistant.id }))
        startStream(assistantID: newID, contextOverride: context, tools: tools)
    }

    // MARK: - 流式请求

    private func startStream(
        assistantID: UUID,
        contextOverride: [ChatMessage]? = nil,
        tools: [ToolDefinition]
    ) {
        guard let preset = appState.activePreset else {
            errorMessage = "请先配置模型预设。"
            return
        }
        guard let keyName = preset.keychainKey,
              let apiKey = KeychainStore.load(forKey: keyName),
              !apiKey.isEmpty else {
            errorMessage = "该预设未配置有效密钥，请在「设置 → 密钥管理」检查。"
            return
        }

        let context = contextOverride ?? messages
        isGenerating = true
        errorMessage = nil

        streamTask?.cancel()
        service.cancel()
        streamTask = Task { [weak self] in
            guard let self else { return }
            let stream = self.service.stream(
                preset: preset,
                messages: context,
                systemPrompt: self.appState.systemPrompt,
                apiKey: apiKey,
                tools: tools
            )
            do {
                for try await delta in stream {
                    try Task.checkCancellation()
                    await MainActor.run {
                        guard let index = self.messages.firstIndex(where: { $0.id == assistantID }) else { return }
                        self.messages[index].content += delta
                    }
                }
                await MainActor.run {
                    self.isGenerating = false
                }
            } catch is CancellationError {
                await MainActor.run {
                    self.isGenerating = false
                }
            } catch {
                await MainActor.run {
                    self.isGenerating = false
                    self.errorMessage = error.localizedDescription
                    if let index = self.messages.firstIndex(where: { $0.id == assistantID }),
                       self.messages[index].content.isEmpty {
                        self.messages.remove(at: index)
                    }
                }
            }
        }
    }

    /// 页面退出时中断请求。
    func cleanup() {
        stopGenerating()
    }
}
