//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI

/// 会话列表主页：搜索、新建、重命名、删除、归档、批量操作入口。
/// 数据源来自 AppState（iOS 17+ SwiftData / iOS 16 JSON 文件）。
struct SessionListView: View {
    @EnvironmentObject private var appState: AppState
    @State private var searchText = ""
    @State private var showArchived = false
    @State private var renaming: ChatSession?
    @State private var renameText = ""

    private var filtered: [ChatSession] {
        let base = appState.sessions.filter { $0.isArchived == showArchived }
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
                        Button {
                            rename(session)
                        } label: {
                            Label("重命名", systemImage: "pencil")
                        }
                        .tint(.blue)
                        Button(role: .destructive) {
                            appState.deleteSession(id: session.id)
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .navigationTitle("会话")
        .navigationDestination(for: UUID.self) { id in
            if let session = appState.sessions.first(where: { $0.id == id }) {
                ChatSessionContainer(session: session, appState: appState)
            }
        }
        .searchable(text: $searchText, prompt: "搜索会话")
        .ishToolbar {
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
                    _ = appState.createSession()
                } label: {
                    Image(systemName: "square.and.pencil")
                }
                .accessibilityLabel("新建会话")
            }
        }
        .alert("重命名会话", isPresented: Binding(
            get: { renaming != nil },
            set: { if !$0 { renaming = nil } }
        )) {
            TextField("会话标题", text: $renameText)
            Button("取消", role: .cancel) { renaming = nil }
            Button("保存") {
                if var session = renaming {
                    let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        session.title = trimmed
                        session.updatedAt = Date()
                        appState.updateSession(session)
                    }
                }
                renaming = nil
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

    private func toggleArchive(_ session: ChatSession) {
        var updated = session
        updated.isArchived.toggle()
        updated.updatedAt = Date()
        appState.updateSession(updated)
    }

    private func rename(_ session: ChatSession) {
        renaming = session
        renameText = session.title
    }
}

/// 会话行。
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

/// 会话容器：持有 ChatViewModel，并把消息变化写回 AppState 持久化。
private struct ChatSessionContainer: View {
    let session: ChatSession
    let appState: AppState
    @StateObject private var viewModel: ChatViewModel

    init(session: ChatSession, appState: AppState) {
        self.session = session
        self.appState = appState
        _viewModel = StateObject(
            wrappedValue: ChatViewModel(messages: session.messages, appState: appState)
        )
    }

    var body: some View {
        ChatView(sessionID: session.id, viewModel: viewModel)
            .environmentObject(appState)
            // iOS 16 兼容：使用单参数 onChange（iOS 17 的双参数形式不可用）
            .onChange(of: viewModel.messages) { newMessages in
                appState.updateMessages(newMessages, for: session.id)
            }
            .onDisappear { viewModel.cleanup() }
    }
}

#Preview {
    NavigationStack {
        SessionListView()
            .environmentObject(AppState())
    }
}
