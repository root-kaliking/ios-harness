//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI
import UIKit
import MarkdownUI

/// 对话详情页：消息气泡、Markdown 渲染、代码块复制、图片消息、分支切换、
/// 流式打字、撤销/重新生成、自适应输入框。
/// 网络与流式逻辑由 ChatViewModel 驱动，本页只负责展示与交互。
struct ChatView: View {
    let sessionID: UUID
    @ObservedObject var viewModel: ChatViewModel
    @EnvironmentObject private var appState: AppState
    @Environment(\.ishUIStyle) private var uiStyle

    @State private var inputText = ""
    @State private var pendingImages: [ImageAttachment] = []
    @State private var showError = false
    @State private var pasteHint: String?
    @FocusState private var isInputFocused: Bool

    // 会话内正文搜索
    @State private var showSearch = false
    @State private var searchText = ""
    @State private var highlightedMessageID: UUID?

    // 语音输入
    @StateObject private var speechInput = SpeechInputService()

    // 本会话插件作用域
    @State private var showSessionPlugins = false

    // P3：@ 上下文提供者候选
    @State private var isLoadingContext = false
    // P3：脚本触发的系统分享
    @State private var scriptShareText: String?

    /// 用户工具 + 本会话生效插件贡献的工具（已过滤全局与会话级开关），交给模型做 function calling。
    private var tools: [ToolDefinition] { appState.effectiveTools(in: sessionID) }

    /// 当前 @ 候选项列表（内置 + 插件提供者），用于横向候选条展示。
    private var contextProviders: [(plugin: InstalledPlugin?, provider: ContextProviderDefinition)] {
        ContextProviderService.builtIns.map { (plugin: nil, provider: $0) }
            + appState.effectiveContextProviders(in: sessionID).map { (plugin: $0.plugin, provider: $0.provider) }
    }

    private var canSend: Bool {
        !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !pendingImages.isEmpty
    }

    /// 本会话已记录的 token 用量（各 assistant 消息累加）。
    private var sessionUsage: TokenUsage {
        viewModel.messages.reduce(TokenUsage.zero) { result, message in
            guard let usage = message.usage else { return result }
            return result + usage
        }
    }

    /// 正文搜索结果：在当前可见消息里按内容匹配（大小写不敏感），工具消息也纳入。
    private var searchResults: [ChatMessage] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        return viewModel.visibleMessages.filter {
            $0.content.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if viewModel.lastTrimmedCount > 0 {
                contextTrimBanner(viewModel.lastTrimmedCount)
            }
            messageList
            if sessionUsage.totalTokens > 0 {
                usageBar(sessionUsage)
            }
            Divider()
            if let toolName = viewModel.activeToolName {
                toolActivityBanner(toolName)
            }
            inputBar
        }
        .ishAmbientBackground()
        .navigationTitle("对话")
        .navigationBarTitleDisplayMode(.inline)
        .ishToolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    withAnimation { showSearch.toggle() }
                    if !showSearch { highlightedMessageID = nil }
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .accessibilityLabel("搜索本会话消息")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        showSessionPlugins = true
                    } label: {
                        Label("本会话插件", systemImage: "puzzlepiece.extension")
                    }
                    Divider()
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
        .overlay(alignment: .top) {
            if showSearch {
                searchPanel
            }
        }
        .onAppear {
            // 外部分享新建会话后，草稿填入输入框。
            if let draft = appState.pendingDraft {
                inputText = draft
                appState.pendingDraft = nil
                isInputFocused = true
            }
        }
        .sheet(isPresented: $showSessionPlugins) {
            SessionPluginScopeView(sessionID: sessionID)
                .environmentObject(appState)
        }
        .sheet(isPresented: Binding(
            get: { scriptShareText != nil },
            set: { if !$0 { scriptShareText = nil } }
        )) {
            TextShareActivityView(text: scriptShareText ?? "")
        }
        .onReceive(NotificationCenter.default.publisher(for: .ishScriptShareRequest)) { notification in
            if let text = notification.userInfo?["text"] as? String {
                scriptShareText = text
            }
        }
    }

    /// 会话内正文搜索面板：输入即时过滤，点击结果滚动定位并高亮对应气泡。
    private var searchPanel: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜索本会话消息正文…", text: $searchText)
                    .textFieldStyle(.plain)
                    .focused($isInputFocused)
                if !searchText.isEmpty {
                    Text("\(searchResults.count) 条")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button("关闭") {
                    withAnimation {
                        showSearch = false
                        searchText = ""
                        highlightedMessageID = nil
                    }
                    isInputFocused = false
                }
                .font(.caption)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color(uiColor: .secondarySystemBackground))

            if !searchText.isEmpty {
                Divider()
                if searchResults.isEmpty {
                    Text("没有匹配的消息")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                } else {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(searchResults) { message in
                                Button {
                                    highlightedMessageID = message.id
                                    isInputFocused = false
                                } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Label(message.role == .user ? "你" : "AI",
                                              systemImage: message.role == .user ? "person" : "cpu")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                        Text(message.content)
                                            .font(.caption)
                                            .lineLimit(2)
                                            .frame(maxWidth: 200, alignment: .leading)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .background(
                                        highlightedMessageID == message.id
                                            ? Color.yellow.opacity(0.25)
                                            : Color(uiColor: .tertiarySystemBackground)
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                    }
                    .frame(maxHeight: 110)
                }
            }
        }
        .background(Color(uiColor: .systemBackground))
        .shadow(color: .black.opacity(0.12), radius: 6, y: 4)
        .onAppear { isInputFocused = true }
    }

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 16) {
                    ForEach(viewModel.visibleMessages) { message in
                        messageRow(message)
                            .id(message.id)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: highlightedMessageID) { targetID in
                guard let targetID else { return }
                withAnimation(.easeInOut(duration: 0.3)) {
                    proxy.scrollTo(targetID, anchor: .center)
                }
            }
        }
    }

    private func messageRow(_ message: ChatMessage) -> some View {
        let branch = viewModel.branchContext(for: message)
        let switchAction: ((Int) -> Void)?
        if let branch = branch {
            switchAction = { delta in viewModel.switchBranch(from: branch, by: delta) }
        } else {
            switchAction = nil
        }
        return MessageBubble(
            message: message,
            isStreaming: isStreaming(message),
            branch: branch,
            onSwitchBranch: switchAction,
            highlighted: highlightedMessageID == message.id,
            onInsertText: { text in
                inputText = inputText.isEmpty ? text : inputText + "\n" + text
                isInputFocused = true
            }
        )
    }

    private func isStreaming(_ message: ChatMessage) -> Bool {
        guard viewModel.isGenerating, message.role == .assistant else { return false }
        let lastAssistant = viewModel.messages.last { $0.role == .assistant }
        return lastAssistant?.id == message.id
    }

    /// 上下文裁剪提示：告知用户本次请求丢弃了较早的消息。
    private func contextTrimBanner(_ count: Int) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "scissors")
            Text("上下文超限，已省略 \(count) 条较早消息")
                .font(.caption)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .foregroundStyle(.secondary)
        .background(Color.orange.opacity(0.08))
    }

    /// 本会话 token 用量条：输入/输出 + 估算费用（无匹配单价时显示"未定价"）。
    private func usageBar(_ usage: TokenUsage) -> some View {
        let modelName = appState.activePreset?.modelName ?? ""
        let cost = CostEstimator.costUSD(
            usage: usage,
            modelName: modelName,
            customRules: appState.priceRules,
            catalogRules: appState.catalogRules
        )
        return HStack(spacing: 12) {
            Label("↑\(usage.promptTokens)  ↓\(usage.completionTokens) token", systemImage: "number")
                .font(.caption2)
            Spacer()
            if let cost {
                Text("约 \(CostEstimator.formatUSD(cost))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                Text("未定价")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .foregroundStyle(.secondary)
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
            if let pasteHint {
                Text(pasteHint)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if speechInput.isRecording {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(speechInput.transcript.isEmpty ? "正在聆听…" : speechInput.transcript)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.red.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }

            if !pendingImages.isEmpty {
                pendingImageStrip
            }

            if !appState.effectiveCommands(in: sessionID).isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(appState.effectiveCommands(in: sessionID)) { template in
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
            }

            // P3：@ 上下文提供者候选条——输入 @ 后展示可插入的动态上下文。
            if !contextProviders.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(contextProviders, id: \.provider.id) { entry in
                            Button {
                                insertContext(entry.provider, plugin: entry.plugin)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "at")
                                    Text(entry.provider.title.isEmpty ? entry.provider.trigger : entry.provider.title)
                                }
                                .font(.caption)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.teal.opacity(0.12))
                                .foregroundStyle(Color.teal)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(isLoadingContext)
                        }
                    }
                }
            }

            HStack(alignment: .bottom, spacing: 8) {
                Button {
                    pasteImageFromClipboard()
                } label: {
                    Image(systemName: "photo.on.rectangle")
                        .font(.title3)
                        .frame(width: 36, height: 36)
                }
                .accessibilityLabel("从剪贴板粘贴图片")
                .foregroundStyle(Color.accentColor)

                // 语音输入：点击开始/停止，识别文本自动填入输入框。
                Button {
                    toggleSpeechInput()
                } label: {
                    Image(systemName: speechInput.isRecording ? "mic.fill" : "mic")
                        .font(.title3)
                        .frame(width: 36, height: 36)
                        .foregroundStyle(speechInput.isRecording ? Color.red : Color.accentColor)
                        .symbolRenderingMode(.palette)
                }
                .accessibilityLabel(speechInput.isRecording ? "停止语音输入" : "语音输入")
                .disabled(viewModel.isGenerating)

                TextField("输入消息…", text: $inputText, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...6)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .ishSurface(cornerRadius: 18, tintOpacity: 0.10, shadow: false)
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
                    .disabled(!canSend)
                    .accessibilityLabel("发送")
                    .frame(minWidth: 44, minHeight: 44)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background {
            if uiStyle == .liquidGlass {
                Rectangle().fill(.ultraThinMaterial)
            } else {
                Color(uiColor: .systemBackground)
            }
        }
    }

    /// 待发送图片的缩略图条，可单张移除。
    private var pendingImageStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(pendingImages) { attachment in
                    ZStack(alignment: .topTrailing) {
                        if let image = UIImage(data: attachment.data) {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 64, height: 64)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        Button {
                            pendingImages.removeAll { $0.id == attachment.id }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 18))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, .black.opacity(0.55))
                        }
                        .buttonStyle(.plain)
                        .offset(x: 6, y: -6)
                        .accessibilityLabel("移除图片")
                    }
                }
            }
            .padding(.top, 6)
            .padding(.trailing, 6)
        }
    }

    private func send() {
        guard canSend else { return }
        let text = inputText
        let images = pendingImages
        inputText = ""
        pendingImages = []
        viewModel.send(text, images: images, tools: tools)
        isInputFocused = false
    }

    /// 切换语音识别：开始/停止，结束时把转写结果追加到输入框。
    private func toggleSpeechInput() {
        if speechInput.isRecording {
            speechInput.stopRecording()
            let text = speechInput.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                inputText = inputText.isEmpty ? text : inputText + " " + text
            }
        } else {
            Task { await speechInput.startRecording() }
        }
    }

    private func applyTemplate(_ template: PromptTemplate) {
        inputText = template.content
        isInputFocused = true
    }

    /// P3：插入上下文提供者内容。若输入末尾有未完成的 @trigger，先移除它再插入。
    private func insertContext(_ provider: ContextProviderDefinition, plugin: InstalledPlugin?) {
        isLoadingContext = true
        // 移除末尾正在输入的 @trigger（若有）。
        if let atIndex = inputText.lastIndex(of: "@") {
            let after = inputText[inputText.index(after: atIndex)...]
            if !after.contains(where: { $0.isWhitespace || $0.isNewline }) {
                inputText = String(inputText[..<atIndex])
            }
        }
        let query = provider.trigger
        Task { @MainActor in
            let content = await ContextProviderService.content(
                for: provider,
                plugin: plugin,
                query: query,
                appState: appState
            )
            if !content.isEmpty {
                let separator = inputText.isEmpty ? "" : "\n"
                inputText += separator + content
            } else {
                appState.pluginInstallMessage = "上下文「\(provider.title)」未返回内容"
            }
            isLoadingContext = false
            isInputFocused = true
        }
    }

    private func pasteImageFromClipboard() {
        guard let image = UIPasteboard.general.image,
              let attachment = ImageAttachment.compressed(from: image) else {
            pasteHint = "剪贴板中没有图片，请先复制一张图片"
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                pasteHint = nil
            }
            return
        }
        pasteHint = nil
        pendingImages.append(attachment)
    }
}

/// 单条消息气泡。用户消息右对齐填充强调色并展示图片，AI 消息左对齐用 Markdown 渲染；
/// tool 消息以系统卡片样式展示工具名与执行结果；多分支回复提供 1/N 切换器。
private struct MessageBubble: View {
    let message: ChatMessage
    let isStreaming: Bool
    let branch: BranchContext?
    let onSwitchBranch: ((Int) -> Void)?
    var highlighted: Bool = false
    /// P4：富结果按钮/表单点击后把文本填入输入框。
    var onInsertText: ((String) -> Void)?
    @ObservedObject private var synth = SpeechSynthesisService.shared
    @Environment(\.ishUIStyle) private var uiStyle

    /// 气泡最大宽度。留出屏幕左右边距、对侧 Spacer(48) 与气泡内边距后取剩余宽度，
    /// 短文本按内容自适应、长文本在此上限内换行，避免 .infinity 把气泡撑满整行。
    private var bubbleMaxWidth: CGFloat {
        // 32 = 列表左右各 16；48 = 对侧 Spacer；28 = 气泡左右 padding 各 14；8 = 余量。
        // 绝对封顶 520，避免 iPad 宽屏下气泡过宽。
        min(520, max(180, UIScreen.main.bounds.width - 116))
    }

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
                        .overlay {
                            if highlighted {
                                RoundedRectangle(cornerRadius: 16)
                                    .stroke(Color.yellow, lineWidth: 2.5)
                                    .shadow(color: .yellow.opacity(0.5), radius: 6)
                            }
                        }
                }

                HStack(spacing: 8) {
                    if let branch, branch.count > 1 {
                        branchSwitcher(branch)
                    }
                    // AI 回复朗读：仅对已生成完、有正文的 assistant 消息显示。
                    if message.role == .assistant && !isStreaming && !message.content.isEmpty {
                        Button {
                            if synth.isSpeaking {
                                synth.stop()
                            } else {
                                synth.speak(message.content)
                            }
                        } label: {
                            Image(systemName: synth.isSpeaking ? "speaker.wave.2.fill" : "speaker.wave.2")
                                .font(.caption2)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(synth.isSpeaking ? "停止朗读" : "朗读回复")
                    }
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

    private func branchSwitcher(_ branch: BranchContext) -> some View {
        HStack(spacing: 4) {
            Button {
                onSwitchBranch?(-1)
            } label: {
                Image(systemName: "chevron.left")
                    .opacity(branch.index == 0 ? 0.25 : 1)
            }
            .disabled(branch.index == 0)

            Text("\(branch.index + 1)/\(branch.count)")
                .monospacedDigit()

            Button {
                onSwitchBranch?(1)
            } label: {
                Image(systemName: "chevron.right")
                    .opacity(branch.index == branch.count - 1 ? 0.25 : 1)
            }
            .disabled(branch.index == branch.count - 1)
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .buttonStyle(.plain)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("回复分支 \(branch.index + 1) / \(branch.count)")
    }

    /// 工具结果卡片。展示工具名、状态与返回内容；P4 支持富结果（卡片/表格/表单）。
    private var toolCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(message.toolName ?? "工具")
                    .font(.caption.weight(.semibold))
            } icon: {
                Image(systemName: "wrench.and.screwdriver")
            }
            .foregroundStyle(.orange)

            if let rich = message.toolRichContent {
                RichToolResultView(content: rich) { text in
                    onInsertText?(text)
                }
            } else {
                Text(message.content)
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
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
                    .markdownBlockStyle(\.codeBlock) { configuration in
                        ISHCodeBlockView(configuration: configuration)
                    }
                    .frame(maxWidth: bubbleMaxWidth, alignment: .leading)
            }
        case .user:
            VStack(alignment: .trailing, spacing: 8) {
                if let images = message.imageAttachments, !images.isEmpty {
                    ForEach(images) { attachment in
                        if let image = UIImage(data: attachment.data) {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: 200, maxHeight: 200)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }
                if !message.content.isEmpty {
                    Text(message.content)
                        .foregroundStyle(.white)
                }
            }
            .frame(maxWidth: bubbleMaxWidth, alignment: .trailing)
        default:
            Text(message.content)
        }
    }

    @ViewBuilder
    private var bubbleBackground: some View {
        if message.role == .user {
            // 用户气泡保留强调色 + 白字，确保对比度；玻璃模式叠加高光描边。
            Color.accentColor
                .overlay {
                    if uiStyle == .liquidGlass {
                        RoundedRectangle(cornerRadius: 16)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.55), Color.white.opacity(0.05)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1
                            )
                    }
                }
        } else {
            // 助手气泡：经典用系统次级背景；玻璃模式用材质 + 镜面光带 + 边缘聚光 + 厚度描边。
            if uiStyle == .liquidGlass {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(.thinMaterial)
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.accentColor.opacity(0.10))
                    // 斜向镜面光带——液态感的核心。
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(LinearGradient(
                            colors: [Color.white.opacity(0), Color.white.opacity(0.30), Color.white.opacity(0.06), Color.white.opacity(0)],
                            startPoint: UnitPoint(x: -0.1, y: 0), endPoint: UnitPoint(x: 1.05, y: 1)))
                    // 顶部高光
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(LinearGradient(
                            colors: [Color.white.opacity(0.45), Color.white.opacity(0.0)],
                            startPoint: .top, endPoint: .center))
                    // 边缘聚光（上亮下暗）
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.85), Color.white.opacity(0.15), Color.black.opacity(0.10)],
                                startPoint: .top, endPoint: .bottom),
                            lineWidth: 1.1)
                }
            } else {
                Color(uiColor: .secondarySystemBackground)
            }
        }
    }
}

/// P3：脚本通过 ish.share(text) 提交的纯文本系统分享面板。
private struct TextShareActivityView: UIViewControllerRepresentable {
    let text: String
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [text], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in dismiss() }
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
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
