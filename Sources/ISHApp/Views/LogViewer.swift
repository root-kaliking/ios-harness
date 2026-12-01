//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI

/// 诊断日志查看器：分页浏览应用日志与崩溃报告，支持清空与系统分享导出。
/// 日志只含事件元信息，不含会话正文与 API 密钥。
struct LogViewer: View {
    @State private var tab: LogTab = .app
    @State private var entries: [LogEntry] = []
    @State private var crashText: String = ""
    @State private var levelFilter: LogLevel?
    @State private var showClearConfirm = false
    @State private var showExport = false
    @State private var exportURL: URL?
    @State private var notice: String?

    private enum LogTab: String, CaseIterable {
        case app = "应用日志"
        case crash = "崩溃报告"
    }

    private var filteredEntries: [LogEntry] {
        guard let levelFilter else { return entries }
        return entries.filter { $0.level == levelFilter }
    }

    var body: some View {
        List {
            Picker("类型", selection: $tab) {
                ForEach(LogTab.allCases, id: \.self) { t in
                    Text(t.rawValue).tag(t)
                }
            }
            .pickerStyle(.segmented)
            .listRowInsets(EdgeInsets())

            if tab == .app {
                Section {
                    Picker("级别", selection: $levelFilter) {
                        Text("全部").tag(nil as LogLevel?)
                        ForEach(LogLevel.allCases, id: \.self) { level in
                            Text(level.rawValue.trimmingCharacters(in: .whitespaces)).tag(level as LogLevel?)
                        }
                    }
                    .pickerStyle(.menu)
                } header: {
                    Text("筛选（\(filteredEntries.count) 条）")
                }

                Section {
                    if filteredEntries.isEmpty {
                        Text("暂无日志记录。")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(filteredEntries) { entry in
                            logRow(entry)
                        }
                    }
                }
            } else {
                Section {
                    if crashText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("暂无崩溃记录。这是好事。")
                            .foregroundStyle(.secondary)
                    } else {
                        Text(crashText)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                    }
                } header: {
                    Text("崩溃堆栈")
                } footer: {
                    Text("崩溃捕获尽力而为，覆盖异常与常见信号，但不保证捕获系统看门狗或内存不足杀进程。")
                }
            }

            Section {
                Button {
                    exportDiagnostics()
                } label: {
                    Label("导出并分享诊断日志", systemImage: "square.and.arrow.up")
                }
                Button(role: .destructive) {
                    showClearConfirm = true
                } label: {
                    Label("清空日志与崩溃记录", systemImage: "trash")
                }
            } header: {
                Text("操作")
            } footer: {
                Text("导出文件为纯文本，含应用日志与崩溃报告。请检查后再分享，日志不含会话正文与 API 密钥。")
            }
        }
        .navigationTitle("诊断日志")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { refresh() }
        .sheet(isPresented: $showExport) {
            if let url = exportURL {
                ShareActivityView(url: url)
            }
        }
        .alert("确认清空", isPresented: $showClearConfirm) {
            Button("取消", role: .cancel) { }
            Button("清空", role: .destructive) {
                LogService.shared.clearAll()
                refresh()
                notice = "日志与崩溃记录已清空。"
            }
        } message: {
            Text("将删除本地全部应用日志与崩溃记录，不可撤销。")
        }
        .alert("提示", isPresented: Binding(
            get: { notice != nil },
            set: { if !$0 { notice = nil } }
        )) {
            Button("好的", role: .cancel) { }
        } message: {
            Text(notice ?? "")
        }
    }

    private func refresh() {
        entries = LogService.shared.recentEntries()
        crashText = LogService.shared.crashText()
    }

    private func exportDiagnostics() {
        guard let url = LogService.shared.exportedLogURL() else {
            notice = "导出失败，请稍后重试。"
            return
        }
        exportURL = url
        showExport = true
    }

    @ViewBuilder
    private func logRow(_ entry: LogEntry) -> some View {
        let time = Self.timeText(entry.timestamp)
        HStack(alignment: .top, spacing: 8) {
            Text(entry.level.symbol)
                .foregroundStyle(color(for: entry.level))
                .fontWeight(.bold)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(entry.level.rawValue.trimmingCharacters(in: .whitespaces))
                        .fontWeight(.semibold)
                    Text(entry.subsystem)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(time)
                        .foregroundStyle(.tertiary)
                }
                .font(.caption2)
                Text(entry.message)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
            }
        }
    }

    private func color(for level: LogLevel) -> Color {
        switch level {
        case .debug: return .secondary
        case .info: return .accentColor
        case .warning: return .orange
        case .error: return .red
        }
    }

    private static func timeText(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f.string(from: date)
    }
}

#Preview {
    NavigationStack {
        LogViewer()
    }
}
