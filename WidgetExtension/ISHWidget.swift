//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import WidgetKit
import SwiftUI

/// ISH 小组件：通过 App Group 读取主 App 写入的会话快照，一键直达最近会话或新建对话。
/// 支持主屏小/中尺寸与锁定屏 accessory 系列（iOS 16+）。

struct ISHWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

struct ISHWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> ISHWidgetEntry {
        ISHWidgetEntry(date: Date(), snapshot: .empty)
    }

    func getSnapshot(in context: Context, completion: @escaping (ISHWidgetEntry) -> Void) {
        completion(ISHWidgetEntry(date: Date(), snapshot: WidgetSnapshotStore.read()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ISHWidgetEntry>) -> Void) {
        let entry = ISHWidgetEntry(date: Date(), snapshot: WidgetSnapshotStore.read())
        // 每 15 分钟刷新一次；主 App 写入快照后系统也会请求刷新。
        let next = Calendar.current.date(byAdding: .minute, value: 15, to: Date()) ?? Date().addingTimeInterval(900)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}

struct ISHWidgetEntryView: View {
    var entry: ISHWidgetEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular:
                circularView
            case .accessoryRectangular:
                rectangularView
            case .accessoryInline:
                inlineView
            case .systemMedium:
                mediumView
            default:
                smallView
            }
        }
        .widgetURL(URL(string: "ish://new"))
    }

    /// 主屏小尺寸：标题 + 最近会话首条。
    private var smallView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "terminal.fill").foregroundStyle(Color.accentColor)
                Text("ISH").font(.headline)
                Spacer()
                Image(systemName: "square.and.pencil").foregroundStyle(.secondary)
            }
            if let first = entry.snapshot.sessions.first {
                link(to: first.id) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(first.title).font(.subheadline.weight(.medium)).lineLimit(1)
                        Text(first.lastMessage).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
            } else {
                Text("还没有会话").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Text("点按新建对话").font(.caption2).foregroundStyle(.tertiary)
        }
        .padding()
    }

    /// 主屏中尺寸：最近会话列表（最多 3 条）。
    private var mediumView: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "terminal.fill").foregroundStyle(Color.accentColor)
                Text("最近会话").font(.headline)
                Spacer()
                Image(systemName: "square.and.pencil").foregroundStyle(.secondary)
            }
            ForEach(entry.snapshot.sessions.prefix(3)) { session in
                link(to: session.id) {
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(session.title).font(.subheadline.weight(.medium)).lineLimit(1)
                            Text(session.lastMessage).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                    }
                }
            }
            if entry.snapshot.sessions.isEmpty {
                Text("点按新建对话开始").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding()
    }

    /// 锁定屏圆形：图标 + 「新对话」。
    private var circularView: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Image(systemName: "terminal.fill").font(.title3)
                Text("ISH").font(.caption2.weight(.semibold))
            }
        }
    }

    /// 锁定屏矩形：最近会话标题。
    private var rectangularView: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Image(systemName: "bubble.left.and.bubble.right")
                Text("ISH 最近会话").font(.caption2)
            }
            if let first = entry.snapshot.sessions.first {
                Text(first.title).font(.headline).lineLimit(1)
                Text(first.lastMessage).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            } else {
                Text("点按新建对话").font(.subheadline)
            }
        }
    }

    /// 锁定屏内联：最近会话标题。
    private var inlineView: some View {
        HStack {
            Image(systemName: "terminal.fill")
            if let first = entry.snapshot.sessions.first {
                Text("ISH · \(first.title)")
            } else {
                Text("ISH · 新建对话")
            }
        }
    }

    /// 每个会话项用 Link 包裹，点击直达该会话；背景点击走 widgetURL 新建对话。
    @ViewBuilder
    private func link(to id: UUID, @ViewBuilder content: () -> some View) -> some View {
        Link(destination: URL(string: "ish://chat?id=\(id.uuidString)")!) {
            content()
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

@main
struct ISHWidget: Widget {
    let kind: String = "ISHWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ISHWidgetProvider()) { entry in
            ISHWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("ISH 会话")
        .description("快速进入最近会话或新建对话。")
        .supportedFamilies([
            .systemSmall, .systemMedium,
            .accessoryCircular, .accessoryRectangular, .accessoryInline
        ])
    }
}
