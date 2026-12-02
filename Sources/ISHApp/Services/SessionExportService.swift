//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation
import UIKit

/// 会话的人类可读导出：Markdown 与 PDF。
/// 与 JSON 导出互补：JSON 用于再导入，Markdown/PDF 用于阅读与分享。
/// 不含 API 密钥；导出内容与当前可见消息一致（按分支展示规则）。
enum SessionExportService {
    /// 时间格式化：导出文件里用可读的本地时间。
    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    // MARK: - Markdown

    /// 导出为 Markdown 文本；多会话时以标题分节。
    static func markdown(sessions: [ChatSession]) -> String {
        var lines: [String] = [
            "# ISH 会话导出",
            "",
            "> 导出时间：\(dateFormatter.string(from: Date()))",
            "> 共 \(sessions.count) 个会话 · 不含 API 密钥",
            ""
        ]
        for session in sessions {
            lines.append(contentsOf: markdownLines(for: session))
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    private static func markdownLines(for session: ChatSession) -> [String] {
        var lines: [String] = [
            "---",
            "",
            "# \(session.title)",
            "",
            "> 创建：\(dateFormatter.string(from: session.createdAt)) · 更新：\(dateFormatter.string(from: session.updatedAt))",
            "> 消息数：\(session.messages.count)\(session.isArchived ? " · 已归档" : "")",
            ""
        ]

        // 按「每个用户消息展示当前分支」的规则挑选可见消息，与 ChatView 一致。
        let visible = visibleMessages(of: session)
        if visible.isEmpty {
            lines.append("（暂无消息）")
        }
        for message in visible {
            let roleTitle: String
            switch message.role {
            case .user: roleTitle = "你"
            case .assistant: roleTitle = "ISH"
            case .tool: roleTitle = "工具：\(message.toolName ?? "未命名")"
            case .system: roleTitle = "系统"
            }
            lines.append("## \(roleTitle) · \(dateFormatter.string(from: message.createdAt))")
            lines.append("")
            if message.content.isEmpty {
                lines.append("（空）")
            } else {
                lines.append(message.content)
            }
            // 工具调用参数对极客有价值，折叠在引用块里。
            if let calls = message.toolCalls, !calls.isEmpty {
                lines.append("")
                lines.append("> 工具调用：")
                for call in calls {
                    lines.append("> - \(call.name)(\(call.arguments))")
                }
            }
            if let images = message.imageAttachments, !images.isEmpty {
                lines.append("")
                lines.append("> [图片 ×\(images.count)]")
            }
            if let usage = message.usage, usage.totalTokens > 0 {
                lines.append("")
                lines.append("> token：↑\(usage.promptTokens) ↓\(usage.completionTokens)")
            }
            lines.append("")
        }
        return lines
    }

    /// 与 ChatViewModel.visibleMessages 相同的分支筛选：每个用户消息只取最后一条 assistant 分支，
    /// 工具消息按分支归属过滤。导出为静态快照，故用默认「最新分支」策略。
    private static func visibleMessages(of session: ChatSession) -> [ChatMessage] {
        let messages = session.messages
        var assistantByOwner: [UUID: ChatMessage] = [:]
        for message in messages where message.role == .assistant {
            if let owner = ownerID(of: message, in: messages) {
                // 后出现的分支覆盖前面的，视为最新。
                assistantByOwner[owner] = message
            }
        }
        var result: [ChatMessage] = []
        var visibleBranchIDs = Set<UUID>()
        for message in messages {
            switch message.role {
            case .user:
                result.append(message)
                if let assistant = assistantByOwner[message.id] {
                    result.append(assistant)
                    visibleBranchIDs.insert(assistant.branchID)
                }
            case .assistant:
                if ownerID(of: message, in: messages) == nil {
                    result.append(message)
                    visibleBranchIDs.insert(message.branchID)
                }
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

    private static func ownerID(of assistant: ChatMessage, in messages: [ChatMessage]) -> UUID? {
        if let replyToID = assistant.replyToID { return replyToID }
        guard let index = messages.firstIndex(where: { $0.id == assistant.id }) else { return nil }
        return messages[..<index].last { $0.role == .user && $0.branchID == assistant.branchID }?.id
    }

    // MARK: - PDF

    /// 导出为 PDF Data。使用 UIGraphicsPDFRenderer 分页绘制纯文本，中文用系统字体自动回退。
    static func pdf(sessions: [ChatSession]) throws -> Data {
        let pageWidth: CGFloat = 595   // A4 宽（pt）
        let pageHeight: CGFloat = 842
        let margin: CGFloat = 40
        let bodyFont = UIFont.systemFont(ofSize: 11)
        let titleFont = UIFont.boldSystemFont(ofSize: 18)
        let headingFont = UIFont.boldSystemFont(ofSize: 13)
        let lineHeight: CGFloat = 16

        let format = UIGraphicsPDFRendererFormat()
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight), format: format)

        // 先把所有会话摊平成 (文本, 字体) 行序列，绘制时按页高分页。
        var rows: [(text: String, font: UIFont)] = []
        rows.append(("ISH 会话导出", titleFont))
        rows.append(("导出时间：\(dateFormatter.string(from: Date())) · 共 \(sessions.count) 个会话", bodyFont))
        rows.append(("", bodyFont))
        for session in sessions {
            rows.append(("━━━ \(session.title) ━━━", headingFont))
            rows.append(("更新：\(dateFormatter.string(from: session.updatedAt))", bodyFont))
            let visible = visibleMessages(of: session)
            if visible.isEmpty {
                rows.append(("（暂无消息）", bodyFont))
            }
            for message in visible {
                let roleTitle: String
                switch message.role {
                case .user: roleTitle = "你"
                case .assistant: roleTitle = "ISH"
                case .tool: roleTitle = "工具：\(message.toolName ?? "未命名")"
                case .system: roleTitle = "系统"
                }
                rows.append(("[\(roleTitle)] \(dateFormatter.string(from: message.createdAt))", headingFont))
                // 按换行拆分，长行按宽度粗略折行，避免溢出右边界。
                for paragraph in message.content.split(separator: "\n", omittingEmptySubsequences: false) {
                    let wrapped = wrap(String(paragraph), font: bodyFont, maxWidth: pageWidth - margin * 2)
                    if wrapped.isEmpty { rows.append(("", bodyFont)) }
                    for line in wrapped { rows.append((line, bodyFont)) }
                }
                if let calls = message.toolCalls, !calls.isEmpty {
                    for call in calls {
                        rows.append(("  工具调用: \(call.name) \(call.arguments)", bodyFont))
                    }
                }
                rows.append(("", bodyFont))
            }
            rows.append(("", bodyFont))
        }

        let data = renderer.pdfData { context in
            var y = margin
            func newPageIfNeeded() {
                if y + lineHeight > pageHeight - margin {
                    context.beginPage()
                    y = margin
                }
            }
            newPageIfNeeded() // 首页
            for row in rows {
                newPageIfNeeded()
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: row.font,
                    .foregroundColor: UIColor.label
                ]
                let attributed = NSAttributedString(string: row.text, attributes: attributes)
                attributed.draw(at: CGPoint(x: margin, y: y))
                y += lineHeight
            }
        }
        return data
    }

    /// 按字体宽度粗略折行：逐字符累加，超过最大宽度则换行。中文/英文均可处理。
    private static func wrap(_ text: String, font: UIFont, maxWidth: CGFloat) -> [String] {
        guard !text.isEmpty else { return [] }
        var lines: [String] = []
        var current = ""
        for ch in text {
            let candidate = current + String(ch)
            let width = (candidate as NSString).size(withAttributes: [.font: font]).width
            if width > maxWidth && !current.isEmpty {
                lines.append(current)
                current = String(ch)
            } else {
                current = candidate
            }
        }
        if !current.isEmpty { lines.append(current) }
        return lines
    }
}
