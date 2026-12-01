//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI

/// 请求/响应调试面板：列出最近的模型请求，查看原始请求体、SSE 事件流、
/// 状态码、耗时与错误。面向极客排障，密钥已在记录时脱敏。
/// 注意：请求体与响应可能含对话正文，分享前 UI 给出提示。
struct DebugConsoleView: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject private var debug = DebugLogService.shared
    @State private var selectedEntry: DebugEntry?
    @State private var showClearConfirm = false
    @State private var exportURL: URL?
    @State private var showExport = false

    private var dateFormatter: DateFormatter {
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .medium
        return f
    }

    var body: some View {
        List {
            Section {
                Toggle("记录请求", isOn: $debug.isEnabled)
            } footer: {
                Text("开启后记录最近 \(DebugLogService.capacityForDisplay) 次请求的原始数据，仅存于本机内存，重启后清空。")
            }

            Section {
                if debug.entries.isEmpty {
                    emptyState
                } else {
                    ForEach(debug.entries) { entry in
                        Button {
                            selectedEntry = entry
                        } label: {
                            DebugEntryRow(entry: entry, formatter: dateFormatter)
                        }
                        .buttonStyle(.plain)
                    }
                }
            } header: {
                Text("最近请求 \(debug.entries.count)")
            }
        }
        .navigationTitle("请求调试")
        .navigationBarTitleDisplayMode(.inline)
        .ishToolbar {
            ToolbarItem(placement: .topBarLeading) {
                if !debug.entries.isEmpty {
                    Button {
                        exportURL = debug.exportedURL()
                        showExport = exportURL != nil
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("导出调试记录")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                if !debug.entries.isEmpty {
                    Button(role: .destructive) {
                        showClearConfirm = true
                    } label: {
                        Image(systemName: "trash")
                    }
                    .accessibilityLabel("清空记录")
                }
            }
        }
        .sheet(item: $selectedEntry) { entry in
            NavigationStack {
                DebugEntryDetailView(entry: entry)
                    .ishToolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { selectedEntry = nil }
                        }
                    }
            }
        }
        .sheet(isPresented: $showExport) {
            if let url = exportURL {
                ShareActivityView(url: url)
            }
        }
        .alert("清空调试记录", isPresented: $showClearConfirm) {
            Button("取消", role: .cancel) { }
            Button("清空", role: .destructive) { debug.clear() }
        } message: {
            Text("将删除内存中所有请求记录，不可撤销。")
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "ladybeetle")
                .font(.system(size: 36))
                .foregroundStyle(.secondary)
            Text("暂无请求记录")
                .font(.headline)
            Text("发送一条消息后，这里会显示原始请求与响应细节。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }
}

/// 调试记录列表行：模型名、状态徽标、耗时、时间。
private struct DebugEntryRow: View {
    let entry: DebugEntry
    let formatter: DateFormatter

    var body: some View {
        HStack(spacing: 10) {
            statusIcon
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(entry.modelName.isEmpty ? entry.presetName : entry.modelName)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                    Spacer()
                    if let duration = entry.duration {
                        Text(String(format: "%.2fs", duration))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 8) {
                    Text(entry.statusText)
                        .font(.caption)
                        .foregroundStyle(statusColor)
                    if let code = entry.statusCode {
                        Text("HTTP \(code)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Text("\(entry.events.count) 事件")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Spacer()
                    Text(formatter.string(from: entry.startedAt))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var statusIcon: some View {
        Image(systemName: {
            switch entry.outcome {
            case .success: return "checkmark.circle.fill"
            case .failed: return "xmark.circle.fill"
            case .cancelled: return "minus.circle.fill"
            case .inFlight: return "clock.circle.fill"
            }
        }())
        .foregroundStyle(statusColor)
    }

    private var statusColor: Color {
        switch entry.outcome {
        case .success: return .green
        case .failed: return .red
        case .cancelled: return .orange
        case .inFlight: return .blue
        }
    }
}

/// 单条请求详情：分标签页展示请求体与 SSE 事件流，支持纯文本复制。
private struct DebugEntryDetailView: View {
    let entry: DebugEntry
    @State private var tab = 0

    var body: some View {
        VStack(spacing: 0) {
            Picker("详情", selection: $tab) {
                Text("概览").tag(0)
                Text("请求体").tag(1)
                Text("SSE 事件").tag(2)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            // iOS 16 下避免对 some View 计算属性用 .tab()，改为按选中项条件渲染。
            Group {
                switch tab {
                case 1: requestBody
                case 2: events
                default: overview
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle(entry.modelName.isEmpty ? "请求详情" : entry.modelName)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var overview: some View {
        List {
            Section {
                DetailKV("预设", entry.presetName)
                DetailKV("模型", entry.modelName)
                DetailKV("接口", entry.endpoint)
                DetailKV("请求地址", entry.requestURL)
                if let code = entry.statusCode {
                    DetailKV("HTTP 状态", "\(code)")
                }
                if let duration = entry.duration {
                    DetailKV("耗时", String(format: "%.2f 秒", duration))
                }
                DetailKV("结果", entry.statusText)
            } header: {
                Text("基本信息")
            }

            Section {
                ForEach(entry.headers.keys.sorted(), id: \.self) { key in
                    DetailKV(key, entry.headers[key] ?? "")
                }
            } header: {
                Text("请求头（已脱敏）")
            }

            if let error = entry.errorMessage, !error.isEmpty {
                Section {
                    Text(error)
                        .font(.footnote.monospaced())
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                } header: {
                    Text("错误")
                }
            }
        }
    }

    private var requestBody: some View {
        NavigationStack {
            ScrollView {
                Text(entry.requestBody.isEmpty ? "（空请求体）" : prettyPrinted)
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
            .navigationTitle("请求体")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var events: some View {
        NavigationStack {
            List {
                if entry.events.isEmpty {
                    Text("（无 SSE 事件）")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(entry.events.enumerated()), id: \.offset) { index, raw in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("#\(index + 1)")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                            Text(raw)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .navigationTitle("SSE 事件 \(entry.events.count)")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var prettyPrinted: String {
        guard let data = entry.requestBody.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let pretty = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: pretty, encoding: .utf8) else {
            return entry.requestBody
        }
        return text
    }
}

private struct DetailKV: View {
    let key: String
    let value: String

    init(_ key: String, _ value: String) {
        self.key = key
        self.value = value
    }

    var body: some View {
        HStack(alignment: .top) {
            Text(key)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 82, alignment: .leading)
            Text(value.isEmpty ? "—" : value)
                .font(.footnote)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

#Preview {
    NavigationStack {
        DebugConsoleView()
            .environmentObject(AppState())
    }
}
