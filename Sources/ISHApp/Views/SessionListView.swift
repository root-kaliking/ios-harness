//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI

/// 会话列表主页：搜索、新建、重命名、删除、归档，以及多选批量归档/删除。
/// 数据源来自 AppState（iOS 17+ SwiftData / iOS 16 JSON 文件）。
struct SessionListView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.ishUIStyle) private var uiStyle
    @State private var searchText = ""
    @State private var showArchived = false
    @State private var renaming: ChatSession?
    @State private var renameText = ""
    @State private var showCompare = false

    // 批量选择模式
    @State private var isSelecting = false
    @State private var selection = Set<UUID>()
    @State private var showBatchDeleteConfirm = false

    private var filtered: [ChatSession] {
        let base = appState.sessions.filter { $0.isArchived == showArchived }
        guard !searchText.isEmpty else { return base }
        return base.filter { $0.title.localizedCaseInsensitiveContains(searchText) }
    }

    private var allSelected: Bool {
        !filtered.isEmpty && filtered.allSatisfy { selection.contains($0.id) }
    }

    var body: some View {
        List {
            if filtered.isEmpty {
                emptyState
            } else {
                ForEach(filtered) { session in
                    row(for: session)
                }
            }
        }
        .scrollContentBackground(uiStyle == .liquidGlass ? .hidden : .visible)
        .ishAmbientBackground()
        .navigationTitle(isSelecting ? "已选 \(selection.count) 项" : "会话")
        .navigationDestination(for: UUID.self) { id in
            if let session = appState.sessions.first(where: { $0.id == id }) {
                ChatSessionContainer(session: session, appState: appState)
            }
        }
        .searchable(text: $searchText, prompt: "搜索会话")
        // 编程式跳转：URL Scheme / Widget 点击直达指定会话。
        .background {
            NavigationLink(
                destination: Group {
                    if let id = appState.navigateToSessionID,
                       let session = appState.sessions.first(where: { $0.id == id }) {
                        ChatSessionContainer(session: session, appState: appState)
                    }
                },
                isActive: Binding(
                    get: { appState.navigateToSessionID != nil },
                    set: { if !$0 { appState.navigateToSessionID = nil } }
                )
            ) {
                EmptyView()
            }
            .hidden()
            .frame(width: 0, height: 0)
        }
        .safeAreaInset(edge: .bottom) {
            if isSelecting {
                batchActionBar
            }
        }
        .ishToolbar {
            ToolbarItem(placement: .topBarLeading) {
                if isSelecting {
                    Button("取消") { exitSelectionMode() }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                if !isSelecting {
                    Menu {
                        Button {
                            showArchived.toggle()
                            selection.removeAll()
                        } label: {
                            Label(showArchived ? "查看进行中" : "查看已归档",
                                  systemImage: showArchived ? "tray" : "archivebox")
                        }
                        Divider()
                        Button {
                            enterSelectionMode()
                        } label: {
                            Label("批量操作", systemImage: "checkmark.circle")
                        }
                        Divider()
                        Button {
                            showCompare = true
                        } label: {
                            Label("多模型对比", systemImage: "rectangle.split.3x1")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                if !isSelecting {
                    Button {
                        _ = appState.createSession()
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .accessibilityLabel("新建会话")
                }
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
        .sheet(isPresented: $showCompare) {
            NavigationStack {
                CompareView(appState: appState)
                    .environmentObject(appState)
                    .ishToolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { showCompare = false }
                        }
                    }
            }
        }
        .alert("确认删除 \(selection.count) 个会话", isPresented: $showBatchDeleteConfirm) {
            Button("取消", role: .cancel) { }
            Button("删除", role: .destructive) {
                appState.deleteSessions(ids: selection)
                exitSelectionMode()
            }
        } message: {
            Text("此操作不可撤销。建议先导出备份。")
        }
    }

    @ViewBuilder
    private func row(for session: ChatSession) -> some View {
        if isSelecting {
            Button {
                toggleSelection(session.id)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: selection.contains(session.id) ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(selection.contains(session.id) ? Color.accentColor : Color.secondary)
                    SessionRow(session: session)
                }
            }
            .buttonStyle(.plain)
        } else {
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

    private var batchActionBar: some View {
        HStack(spacing: 0) {
            batchButton(
                title: allSelected ? "取消全选" : "全选",
                icon: allSelected ? "circle.dashed" : "checkmark.circle"
            ) {
                if allSelected {
                    selection.removeAll()
                } else {
                    selection = Set(filtered.map { $0.id })
                }
            }

            batchButton(
                title: showArchived ? "取消归档" : "归档",
                icon: showArchived ? "tray.and.arrow.up" : "archivebox"
            ) {
                appState.setArchived(!showArchived, for: selection)
                exitSelectionMode()
            }

            batchButton(title: "删除", icon: "trash", tint: .red) {
                showBatchDeleteConfirm = true
            }
        }
        .padding(.vertical, 8)
        .background { Rectangle().fill(.ultraThinMaterial) }
        .overlay(alignment: .top) { Divider() }
        .disabled(selection.isEmpty)
        .opacity(selection.isEmpty ? 0.5 : 1)
    }

    private func batchButton(
        title: String,
        icon: String,
        tint: Color = .accentColor,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.title3)
                Text(title)
                    .font(.caption2)
            }
            .frame(maxWidth: .infinity)
            .foregroundStyle(tint)
        }
        .buttonStyle(.plain)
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

    // MARK: - 操作

    private func enterSelectionMode() {
        selection.removeAll()
        withAnimation { isSelecting = true }
    }

    private func exitSelectionMode() {
        selection.removeAll()
        withAnimation { isSelecting = false }
    }

    private func toggleSelection(_ id: UUID) {
        if selection.contains(id) {
            selection.remove(id)
        } else {
            selection.insert(id)
        }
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
    @Environment(\.ishUIStyle) private var uiStyle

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
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
        .ishSurface(cornerRadius: 16, material: .thinMaterial, tintOpacity: 0.08, shadow: uiStyle == .liquidGlass)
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
        let vm = ChatViewModel(messages: session.messages, appState: appState, sessionID: session.id)
        // 自动生成标题：仅在会话仍是默认标题时覆盖，避免覆盖用户手动命名。
        vm.onTitleGenerated = { [weak appState] title in
            guard let appState,
                  let index = appState.sessions.firstIndex(where: { $0.id == session.id }),
                  appState.sessions[index].title == "新会话" else { return }
            appState.sessions[index].title = title
            appState.sessions[index].updatedAt = Date()
            appState.updateSession(appState.sessions[index])
        }
        _viewModel = StateObject(wrappedValue: vm)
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
