//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI

/// 会话列表主页：搜索、新建、重命名、删除、归档、批量操作入口。
/// 骨架阶段用本地示例数据，交互仅搭结构，持久化阶段接 SwiftData。
struct SessionListView: View {
    @EnvironmentObject private var appState: AppState
    @State private var searchText = ""
    @State private var showArchived = false
    @State private var sessions: [ChatSession] = ChatSession.sampleData

    private var filtered: [ChatSession] {
        let base = sessions.filter { $0.isArchived == showArchived }
        guard !searchText.isEmpty else { return base }
        return base.filter { $0.title.localizedCaseInsensitiveContains(searchText) }
    }

    var body: some View {
        List {
            if filtered.isEmpty {
                emptyState
            } else {
                ForEach(filtered) { session in
                    NavigationLink(value: session.id) {
                        SessionRow(session: session)
                    }
                    .swipeActions(edge: .leading, allowsFullSwipe: false) {
                        Button {
                            toggleArchive(session)
                        } label: {
                            Label(session.isArchived ? "取消归档" : "归档",
                                  systemImage: session.isArchived ? "tray.and.arrow.up" : "archivebox")
                        }
                        .tint(.orange)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            delete(session)
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .navigationTitle("会话")
        .navigationDestination(for: UUID.self) { id in
            if let index = sessions.firstIndex(where: { $0.id == id }) {
                ChatSessionContainer(
                    session: Binding(
                        get: { sessions[index] },
                        set: { sessions[index] = $0 }
                    ),
                    appState: appState
                )
            }
        }
        .searchable(text: $searchText, prompt: "搜索会话")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        showArchived.toggle()
                    } label: {
                        Label(showArchived ? "查看进行中" : "查看已归档",
                              systemImage: showArchived ? "tray" : "archivebox")
                    }
                    Divider()
                    Button {
                        // 批量操作入口：后续阶段接入选择模式
                    } label: {
                        Label("批量操作", systemImage: "checkmark.circle")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    createSession()
                } label: {
                    Image(systemName: "square.and.pencil")
                }
                .accessibilityLabel("新建会话")
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: showArchived ? "archivebox" : "bubble.left.and.bubble.right")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text(showArchived ? "暂无归档会话" : (searchText.isEmpty ? "还没有会话" : "没有匹配的会话"))
                .font(.headline)
            if !showArchived && searchText.isEmpty {
                Text("点击右上角新建一个会话开始对话")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }

    private func createSession() {
        withAnimation { sessions.insert(ChatSession(), at: 0) }
    }

    private func delete(_ session: ChatSession) {
        withAnimation { sessions.removeAll { $0.id == session.id } }
    }

    private func toggleArchive(_ session: ChatSession) {
        guard let index = sessions.firstIndex(where: { $0.id == session.id }) else { return }
        withAnimation { sessions[index].isArchived.toggle() }
    }
}

/// 会话行。骨架阶段用静态时间戳展示，后续接相对时间格式化。
private struct SessionRow: View {
    let session: ChatSession

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(session.title)
                .font(.body.weight(.medium))
                .lineLimit(1)
            Text(session.messages.last?.content ?? "暂无消息")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.vertical, 4)
    }
}

/// 会话容器：持有 ChatViewModel，并把消息变化写回会话列表的数据源。
/// 持久化阶段将把 session 换成 SwiftData @Model，此处绑定逻辑可保留。
private struct ChatSessionContainer: View {
    @Binding var session: ChatSession
    let appState: AppState
    @StateObject private var viewModel: ChatViewModel

    init(session: Binding<ChatSession>, appState: AppState) {
        self._session = session
        self.appState = appState
        _viewModel = StateObject(
            wrappedValue: ChatViewModel(messages: session.wrappedValue.messages, appState: appState)
        )
    }

    var body: some View {
        ChatView(sessionID: session.id, viewModel: viewModel)
            .environmentObject(appState)
            .onChange(of: viewModel.messages) { _, newMessages in
                session.messages = newMessages
                session.updatedAt = Date()
            }
            .onDisappear { viewModel.cleanup() }
    }
}

extension ChatSession {
    static let sampleData: [ChatSession] = [
        ChatSession(title: "SwiftUI 性能优化", messages: [
            ChatMessage(role: .user, content: "如何优化 List 的滚动性能？"),
            ChatMessage(role: .assistant, content: "可以从减少视图重建、使用 `id` 稳定标识、避免行的复杂计算等方面入手……")
        ]),
        ChatSession(title: "旅行计划", messages: [
            ChatMessage(role: .user, content: "帮我规划一个三天两夜的行程")
        ]),
        ChatSession(title: "架构讨论", isArchived: true, messages: [
            ChatMessage(role: .user, content: "MVVM 和 TCA 该如何取舍？")
        ])
    ]
}

#Preview {
    NavigationStack {
        SessionListView()
            .environmentObject(AppState())
    }
}
