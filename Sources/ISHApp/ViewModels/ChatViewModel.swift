//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation
import SwiftUI

/// 对话页 ViewModel。管理流式追加、停止生成、撤销、分支式重新生成，
/// 以及「模型请求工具 → 执行 → 回填结果 → 再次请求」的多轮工具调用闭环。
@MainActor
final class ChatViewModel: ObservableObject {
    @Published var messages: [ChatMessage]
    @Published var isGenerating = false
    @Published var errorMessage: String?
    /// 当前正在执行的工具名；UI 借此展示"正在调用工具 X"提示。
    @Published var activeToolName: String?

    private let appState: AppState
    private let service = ChatService()
    private var streamTask: Task<Void, Never>?

    /// 工具调用最大轮次，防止模型反复调用导致死循环。
    private static let maxToolRounds = 8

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
        startStream(assistantID: assistantID, tools: tools, branchID: userMessage.branchID)
    }

    /// 停止生成：取消消费任务与底层网络任务，保留已生成的部分内容。
    func stopGenerating() {
        streamTask?.cancel()
        streamTask = nil
        service.cancel()
        isGenerating = false
        activeToolName = nil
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
    /// 旧回复不删除，数据层保留在历史中（分支切换 UI 后续阶段做）。
    func regenerate(tools: [ToolDefinition]) {
        guard !isGenerating else { return }
        guard let lastAssistant = messages.last(where: { $0.role == .assistant }) else { return }

        let context = Array(messages.prefix(while: { $0.id != lastAssistant.id }))
        let branchID = UUID()
        let newID = UUID()
        messages.append(ChatMessage(id: newID, role: .assistant, content: "", branchID: branchID))
        startStream(assistantID: newID, contextOverride: context, tools: tools, branchID: branchID)
    }

    // MARK: - 流式请求 + 工具调用闭环

    private func startStream(
        assistantID: UUID,
        contextOverride: [ChatMessage]? = nil,
        tools: [ToolDefinition],
        branchID: UUID
    ) {
        guard let preset = appState.activePreset else {
            errorMessage = "请先配置模型预设。"
            removeEmptyAssistant(assistantID)
            return
        }
        guard let keyName = preset.keychainKey,
              let apiKey = KeychainStore.load(forKey: keyName),
              !apiKey.isEmpty else {
            errorMessage = "该预设未配置有效密钥，请在「设置 → 密钥管理」检查。"
            removeEmptyAssistant(assistantID)
            return
        }

        isGenerating = true
        errorMessage = nil

        streamTask?.cancel()
        service.cancel()

        streamTask = Task { [weak self] in
            guard let self else { return }

            var currentAssistantID = assistantID
            var context = contextOverride ?? self.messages
            var rounds = 0

            do {
                while rounds < Self.maxToolRounds {
                    try Task.checkCancellation()
                    rounds += 1

                    let stream = self.service.stream(
                        preset: preset,
                        messages: context,
                        systemPrompt: self.appState.systemPrompt,
                        apiKey: apiKey,
                        tools: tools
                    )

                    var pendingToolCalls: [ToolCall] = []
                    for try await chunk in stream {
                        try Task.checkCancellation()
                        switch chunk {
                        case .text(let delta):
                            if let index = self.messages.firstIndex(where: { $0.id == currentAssistantID }) {
                                self.messages[index].content += delta
                            }
                        case .toolCalls(let calls):
                            pendingToolCalls = calls
                        }
                    }

                    // 没有工具调用 → 闭环结束
                    if pendingToolCalls.isEmpty { break }

                    // 把工具调用记录到当前 assistant 消息，供下一轮请求回填 tool_calls 历史
                    if let index = self.messages.firstIndex(where: { $0.id == currentAssistantID }) {
                        self.messages[index].toolCalls = pendingToolCalls
                    }

                    // 逐个执行工具，结果以 role=.tool 消息回填
                    for call in pendingToolCalls {
                        try Task.checkCancellation()
                        self.activeToolName = call.name
                        let result: ToolResult
                        if let toolDef = tools.first(where: { $0.name == call.name }) {
                            result = await ToolExecutor.execute(call, tool: toolDef)
                        } else {
                            result = ToolResult(
                                callID: call.id,
                                name: call.name,
                                content: "工具执行失败：工具「\(call.name)」未在工具列表中定义或未启用。",
                                isError: true
                            )
                        }
                        self.messages.append(ChatMessage(
                            role: .tool,
                            content: result.content,
                            branchID: branchID,
                            toolCallID: result.callID,
                            toolName: result.name
                        ))
                    }
                    self.activeToolName = nil

                    // 下一轮：新建 assistant 占位，以含 tool 结果的最新消息为上下文
                    let nextID = UUID()
                    self.messages.append(ChatMessage(id: nextID, role: .assistant, content: "", branchID: branchID))
                    currentAssistantID = nextID
                    context = self.messages
                }

                if rounds >= Self.maxToolRounds && self.activeToolName == nil {
                    self.errorMessage = "工具调用已达上限（\(Self.maxToolRounds) 轮），已自动停止以避免循环。"
                }
                self.isGenerating = false
            } catch is CancellationError {
                self.isGenerating = false
                self.activeToolName = nil
            } catch {
                self.isGenerating = false
                self.activeToolName = nil
                self.errorMessage = error.localizedDescription
                self.removeEmptyAssistant(currentAssistantID)
            }
        }
    }

    /// 出错时移除仍为空的 assistant 占位，避免留下无意义气泡。
    private func removeEmptyAssistant(_ id: UUID) {
        if let index = messages.firstIndex(where: { $0.id == id }),
           messages[index].content.isEmpty,
           messages[index].toolCalls == nil {
            messages.remove(at: index)
        }
    }

    /// 页面退出时中断请求。
    func cleanup() {
        stopGenerating()
    }
}
