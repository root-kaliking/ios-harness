//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation
import SwiftUI

/// 某条 assistant 回复所属的分支信息（1/N 切换器用）。
struct BranchContext: Equatable {
    let userID: UUID
    /// 0-based 序号
    let index: Int
    let count: Int
}

/// 对话页 ViewModel。管理流式追加、停止生成、撤销、分支式重新生成与切换，
/// 以及「模型请求工具 → 执行 → 回填结果 → 再次请求」的多轮工具调用闭环。
@MainActor
final class ChatViewModel: ObservableObject {
    @Published var messages: [ChatMessage]
    @Published var isGenerating = false
    @Published var errorMessage: String?
    /// 当前正在执行的工具名；UI 借此展示"正在调用工具 X"提示。
    @Published var activeToolName: String?
    /// 最近一次发送因上下文裁剪丢弃的消息条数；>0 时 UI 给出提示。
    @Published var lastTrimmedCount = 0

    /// 首条消息生成标题后的回调，由容器写回 AppState 的会话标题。在主线程执行。
    var onTitleGenerated: (@MainActor (String) -> Void)?

    /// 用户消息 id → 当前选中的 assistant 分支 branchID。仅内存态，切换不改变持久化数据。
    @Published private var branchSelections: [UUID: UUID] = [:]

    private let appState: AppState
    /// 所属会话 id，用于按会话作用域过滤插件对系统提示词的贡献；nil（如预览）时退回全局。
    private let sessionID: UUID?
    private let service = ChatService()
    private var streamTask: Task<Void, Never>?

    /// 工具调用最大轮次，防止模型反复调用导致死循环。
    private static let maxToolRounds = 8

    init(messages: [ChatMessage], appState: AppState, sessionID: UUID? = nil) {
        self.messages = messages
        self.appState = appState
        self.sessionID = sessionID
    }

    /// 本会话生效的系统提示词（插件片段按会话作用域过滤）。
    private var scopedSystemPrompt: String {
        if let sessionID { return appState.effectiveSystemPrompt(in: sessionID) }
        return appState.effectiveSystemPrompt
    }

    // MARK: - 发送 / 停止 / 撤销 / 重新生成

    /// 发送消息：追加用户消息（可带图片）+ 空 assistant 占位，然后发起流式请求。
    func send(_ text: String, images: [ImageAttachment] = [], tools: [ToolDefinition]) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !(trimmed.isEmpty && images.isEmpty), !isGenerating else { return }

        // 是否为会话首条用户消息（用于自动生成标题，避免后续每条都触发）。
        let isFirstUserMessage = !messages.contains { $0.role == .user }

        let userMessage = ChatMessage(
            role: .user,
            content: trimmed,
            imageAttachments: images.isEmpty ? nil : images
        )
        messages.append(userMessage)

        let assistantID = UUID()
        let assistantMessage = ChatMessage(
            id: assistantID,
            role: .assistant,
            content: "",
            branchID: userMessage.branchID,
            replyToID: userMessage.id
        )
        messages.append(assistantMessage)
        branchSelections[userMessage.id] = userMessage.branchID

        startStream(
            assistantID: assistantID,
            replyToID: userMessage.id,
            tools: tools,
            branchID: userMessage.branchID,
            userMessageID: userMessage.id,
            firstUserText: isFirstUserMessage ? trimmed : nil
        )
    }

    /// 停止生成：取消消费任务与底层网络任务，保留已生成的部分内容。
    func stopGenerating() {
        streamTask?.cancel()
        streamTask = nil
        service.cancel()
        isGenerating = false
        activeToolName = nil
    }

    /// 撤销：移除最后一轮（user 消息及其所有分支回复）。
    func undoLast() {
        guard !messages.isEmpty else { return }
        stopGenerating()
        guard let lastUserIndex = messages.lastIndex(where: { $0.role == .user }) else {
            messages.removeLast()
            return
        }
        let userID = messages[lastUserIndex].id
        messages.removeSubrange(lastUserIndex...)
        branchSelections[userID] = nil
    }

    /// 分支式重新生成：保留旧回复，新增一条分支并重新请求。
    func regenerate(tools: [ToolDefinition]) {
        guard !isGenerating else { return }
        guard let lastAssistant = messages.last(where: { $0.role == .assistant }),
              let userID = branchOwnerID(of: lastAssistant),
              let userIndex = messages.firstIndex(where: { $0.id == userID }) else { return }

        // 上下文截止到该 user 消息，避免把其它分支的回复带入。
        let context = Array(messages[...userIndex])
        let branchID = UUID()
        let newID = UUID()
        messages.append(ChatMessage(
            id: newID,
            role: .assistant,
            content: "",
            branchID: branchID,
            replyToID: userID
        ))
        branchSelections[userID] = branchID
        startStream(
            assistantID: newID,
            replyToID: userID,
            contextOverride: context,
            tools: tools,
            branchID: branchID,
            userMessageID: nil
        )
    }

    // MARK: - 分支展示

    /// 实际渲染的消息序列：每个 user 消息只展示当前选中的 assistant 分支及其工具结果。
    var visibleMessages: [ChatMessage] {
        var branchesByUser: [UUID: [ChatMessage]] = [:]
        for message in messages where message.role == .assistant {
            if let owner = branchOwnerID(of: message) {
                branchesByUser[owner, default: []].append(message)
            }
        }

        var result: [ChatMessage] = []
        var visibleBranchIDs = Set<UUID>()

        for message in messages {
            switch message.role {
            case .user:
                result.append(message)
                guard let branches = branchesByUser[message.id], !branches.isEmpty else { continue }
                let chosenID = branchSelections[message.id] ?? branches[branches.count - 1].branchID
                let branch = branches.first { $0.branchID == chosenID } ?? branches[branches.count - 1]
                result.append(branch)
                visibleBranchIDs.insert(branch.branchID)
            case .assistant:
                // 已归属某个 user 的消息在用户消息处统一渲染，这里跳过。
                if branchOwnerID(of: message) != nil { continue }
                result.append(message)
                visibleBranchIDs.insert(message.branchID)
            case .tool:
                if visibleBranchIDs.contains(message.branchID) {
                    result.append(message)
                }
            case .system:
                result.append(message)
            }
        }
        return result
    }

    /// 该 assistant 消息的分支位置；只有多于一条分支时返回，供 UI 显示切换器。
    func branchContext(for message: ChatMessage) -> BranchContext? {
        guard message.role == .assistant,
              let userID = branchOwnerID(of: message) else { return nil }
        let branches = assistantBranches(forUser: userID)
        guard branches.count > 1 else { return nil }
        let chosenID = branchSelections[userID] ?? branches[branches.count - 1].branchID
        let index = branches.firstIndex { $0.branchID == chosenID } ?? (branches.count - 1)
        return BranchContext(userID: userID, index: index, count: branches.count)
    }

    /// 在分支间循环切换。delta = ±1。
    func switchBranch(from context: BranchContext, by delta: Int) {
        let branches = assistantBranches(forUser: context.userID)
        guard branches.count > 1 else { return }
        let next = (context.index + delta + branches.count) % branches.count
        branchSelections[context.userID] = branches[next].branchID
    }

    private func assistantBranches(forUser userID: UUID) -> [ChatMessage] {
        messages.filter { $0.role == .assistant && branchOwnerID(of: $0) == userID }
    }

    /// 判断 assistant 消息回复的是哪条 user 消息。
    /// 新数据用 replyToID；旧数据回退为「同一 branchID 的最近一条 user 消息」。
    private func branchOwnerID(of assistant: ChatMessage) -> UUID? {
        if let replyToID = assistant.replyToID { return replyToID }
        guard let index = messages.firstIndex(where: { $0.id == assistant.id }) else { return nil }
        return messages[..<index].last { $0.role == .user && $0.branchID == assistant.branchID }?.id
    }

    // MARK: - 流式请求 + 工具调用闭环

    private func startStream(
        assistantID: UUID,
        replyToID: UUID,
        contextOverride: [ChatMessage]? = nil,
        tools: [ToolDefinition],
        branchID: UUID,
        userMessageID: UUID?,
        firstUserText: String? = nil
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
            var context = contextOverride ?? self.visibleMessages
            var rounds = 0
            /// P3：钩子追加的系统提示词片段，跨工具轮次累积。
            var hookSystemAdditions: [String] = []

            do {
                // P3：onUserMessage 钩子——在真正发请求前可改写用户消息文本。
                if let userMessageID,
                   let userIndex = self.messages.firstIndex(where: { $0.id == userMessageID }),
                   let sessionID = self.sessionID {
                    let originalText = self.messages[userIndex].content
                    var hookContext = PluginHookContext(
                        event: .onUserMessage,
                        sessionID: sessionID.uuidString,
                        userText: originalText,
                        modelName: preset.modelName
                    )
                    let hookResult = await PluginHookService.run(
                        event: .onUserMessage,
                        sessionID: sessionID,
                        context: hookContext,
                        appState: self.appState
                    )
                    if let replacement = hookResult.replacement, !replacement.isEmpty {
                        self.messages[userIndex].content = replacement
                        hookContext.userText = replacement
                        context = self.visibleMessages
                    }
                    hookSystemAdditions.append(contentsOf: hookResult.appendSystem)
                }

                while rounds < Self.maxToolRounds {
                    try Task.checkCancellation()
                    rounds += 1

                    // 不把「正在生成的空占位」发给模型，避免空 assistant 破坏协议交替规则。
                    let cleaned = context.filter { !Self.isPlaceholder($0) }
                    // 上下文窗口裁剪：按预设窗口与用户策略保留最近消息，丢弃最旧部分。
                    let trimmed = ContextTrimmer.trim(
                        cleaned,
                        budgetTokens: preset.contextWindowTokens,
                        policy: self.appState.contextPolicy
                    )
                    if rounds == 1 { self.lastTrimmedCount = trimmed.dropped }
                    let requestMessages = trimmed.messages
                    LogService.shared.info(
                        "发起请求 协议=\(preset.apiProtocol.rawValue) 模型=\(preset.modelName) 轮次=\(rounds) 消息数=\(requestMessages.count) 裁剪=\(trimmed.dropped)",
                        subsystem: "Chat"
                    )

                    // P3：onBeforeRequest 钩子——每轮请求前可追加系统提示词。
                    var effectiveSystemPrompt = self.scopedSystemPrompt
                    if let sessionID = self.sessionID {
                        let beforeContext = PluginHookContext(
                            event: .onBeforeRequest,
                            sessionID: sessionID.uuidString,
                            userText: requestMessages.last(where: { $0.role == .user })?.content ?? "",
                            modelName: preset.modelName
                        )
                        let beforeResult = await PluginHookService.run(
                            event: .onBeforeRequest,
                            sessionID: sessionID,
                            context: beforeContext,
                            appState: self.appState
                        )
                        let sessionCreationAdditions = self.appState.sessionHookAdditions[sessionID.uuidString] ?? []
                        let additions = sessionCreationAdditions + hookSystemAdditions + beforeResult.appendSystem
                        if !additions.isEmpty {
                            effectiveSystemPrompt += "\n\n" + additions.joined(separator: "\n")
                        }
                    }

                    let stream = self.service.stream(
                        preset: preset,
                        messages: requestMessages,
                        systemPrompt: effectiveSystemPrompt,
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
                        case .usage(let usage):
                            guard usage.totalTokens > 0 else { break }
                            if let index = self.messages.firstIndex(where: { $0.id == currentAssistantID }) {
                                // 多轮工具调用下同一会话可能有多条 assistant 消息，usage 累加到最后一条。
                                self.messages[index].usage = (self.messages[index].usage ?? .zero) + usage
                            }
                            self.appState.recordUsage(usage)
                        }
                    }

                    // 没有工具调用 → 闭环结束
                    if pendingToolCalls.isEmpty { break }

                    // 记录工具调用，供下一轮请求回填协议历史
                    if let index = self.messages.firstIndex(where: { $0.id == currentAssistantID }) {
                        self.messages[index].toolCalls = pendingToolCalls
                    }

                    // 逐个执行工具，结果以 role=.tool 消息回填
                    for call in pendingToolCalls {
                        try Task.checkCancellation()
                        self.activeToolName = call.name
                        LogService.shared.info("执行工具 \(call.name)（第 \(rounds) 轮）", subsystem: "Tool")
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
                        if result.isError {
                            LogService.shared.warning("工具 \(result.name) 返回错误", subsystem: "Tool")
                        }

                        // P3：onToolResult 钩子——可改写工具结果内容再回填给模型。
                        var finalContent = result.content
                        if let sessionID = self.sessionID {
                            let toolContext = PluginHookContext(
                                event: .onToolResult,
                                sessionID: sessionID.uuidString,
                                toolName: result.name,
                                toolResult: result.content,
                                modelName: preset.modelName
                            )
                            let toolHookResult = await PluginHookService.run(
                                event: .onToolResult,
                                sessionID: sessionID,
                                context: toolContext,
                                appState: self.appState
                            )
                            if let replacement = toolHookResult.replacement, !replacement.isEmpty {
                                finalContent = replacement
                            }
                            hookSystemAdditions.append(contentsOf: toolHookResult.appendSystem)
                        }

                        self.messages.append(ChatMessage(
                            role: .tool,
                            content: finalContent,
                            branchID: branchID,
                            toolCallID: result.callID,
                            toolName: result.name,
                            toolRichContent: result.richContent
                        ))
                    }
                    self.activeToolName = nil

                    // 下一轮：新建 assistant 占位，以含 tool 结果的最新可见消息为上下文
                    let nextID = UUID()
                    self.messages.append(ChatMessage(
                        id: nextID,
                        role: .assistant,
                        content: "",
                        branchID: branchID,
                        replyToID: replyToID
                    ))
                    currentAssistantID = nextID
                    context = self.visibleMessages
                }

                if rounds >= Self.maxToolRounds && self.activeToolName == nil {
                    LogService.shared.warning("工具调用达到上限 \(Self.maxToolRounds) 轮，自动停止", subsystem: "Chat")
                    self.errorMessage = "工具调用已达上限（\(Self.maxToolRounds) 轮），已自动停止以避免循环。"
                }

                // P3：onAssistantMessage 钩子——回复完成后可观察/改写最终回复。
                if let sessionID = self.sessionID,
                   let finalAssistant = self.messages.first(where: { $0.id == currentAssistantID }) {
                    let assistantContext = PluginHookContext(
                        event: .onAssistantMessage,
                        sessionID: sessionID.uuidString,
                        assistantText: finalAssistant.content,
                        modelName: preset.modelName
                    )
                    let assistantHookResult = await PluginHookService.run(
                        event: .onAssistantMessage,
                        sessionID: sessionID,
                        context: assistantContext,
                        appState: self.appState
                    )
                    if let replacement = assistantHookResult.replacement, !replacement.isEmpty,
                       let index = self.messages.firstIndex(where: { $0.id == currentAssistantID }) {
                        self.messages[index].content = replacement
                    }
                }

                // 首条消息成功后异步生成会话标题，不阻塞对话流；失败回退到消息前缀。
                if let firstText = firstUserText {
                    let titlePreset = preset
                    let titleKey = apiKey
                    Task { [weak self] in
                        guard let self else { return }
                        let generated = await TitleGeneratorService.generate(
                            preset: titlePreset,
                            apiKey: titleKey,
                            firstUserText: firstText
                        )
                        let title = generated ?? TitleGeneratorService.fallback(from: firstText)
                        self.onTitleGenerated?(title)
                    }
                }
                self.isGenerating = false
            } catch is CancellationError {
                LogService.shared.info("请求已取消", subsystem: "Chat")
                self.isGenerating = false
                self.activeToolName = nil
            } catch {
                LogService.shared.error("请求失败: \(error.localizedDescription)", subsystem: "Chat")
                self.isGenerating = false
                self.activeToolName = nil
                self.errorMessage = error.localizedDescription

                // P3：onError 钩子——可观察错误或改写展示给用户的错误文案。
                if let sessionID = self.sessionID {
                    let errorContext = PluginHookContext(
                        event: .onError,
                        sessionID: sessionID.uuidString,
                        errorMessage: error.localizedDescription,
                        modelName: preset.modelName
                    )
                    let errorHookResult = await PluginHookService.run(
                        event: .onError,
                        sessionID: sessionID,
                        context: errorContext,
                        appState: self.appState
                    )
                    if let replacement = errorHookResult.replacement, !replacement.isEmpty {
                        self.errorMessage = replacement
                    }
                }
                self.removeEmptyAssistant(currentAssistantID)
            }
        }
    }

    /// 正在生成、尚无内容且无工具调用的 assistant 占位。
    private static func isPlaceholder(_ message: ChatMessage) -> Bool {
        message.role == .assistant
            && message.content.isEmpty
            && (message.toolCalls?.isEmpty ?? true)
    }

    /// 出错时移除仍为空的 assistant 占位，避免留下无意义气泡。
    private func removeEmptyAssistant(_ id: UUID) {
        if let index = messages.firstIndex(where: { $0.id == id }),
           Self.isPlaceholder(messages[index]) {
            messages.remove(at: index)
        }
    }

    /// 页面退出时中断请求。
    func cleanup() {
        stopGenerating()
    }
}
