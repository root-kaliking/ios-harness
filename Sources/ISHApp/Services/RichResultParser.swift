//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation

/// 富工具结果解析器（P4）。
/// 工具（脚本 / 远程 / 钩子）的输出若符合以下两种 JSON 约定之一，即解析为富结果：
/// 1) 包裹式：{ "modelText": "给模型的文本", "ishRich": { "type": "cards", ... } }
/// 2) 直写式：{ "type": "cards"|"table"|"form", ... }
///
/// 解析成功后：richContent 供 UI 渲染，modelText（或紧凑描述）回填给模型。
/// 解析失败或不含富结构时返回 nil，工具输出按纯文本处理，完全向后兼容。
enum RichResultParser {

    struct Parsed {
        var modelText: String
        var rich: RichToolContent
    }

    static func parse(_ raw: String) -> Parsed? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = trimmed.data(using: .utf8),
              let any = try? JSONSerialization.jsonObject(with: data),
              let object = any as? [String: Any] else { return nil }

        // 包裹式：优先取 ishRich。
        if let richObject = object["ishRich"] as? [String: Any],
           let rich = decodeRich(richObject) {
            let modelText = object["modelText"] as? String
                ?? object["content"] as? String
                ?? fallbackText(for: rich)
            return Parsed(modelText: modelText, rich: rich)
        }

        // 直写式：对象本身含 type + 对应载荷。
        if let rich = decodeRich(object) {
            let modelText = object["modelText"] as? String ?? fallbackText(for: rich)
            return Parsed(modelText: modelText, rich: rich)
        }
        return nil
    }

    private static func decodeRich(_ object: [String: Any]) -> RichToolContent? {
        guard let type = object["type"] as? String else { return nil }
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let rich = try? JSONDecoder().decode(RichToolContent.self, from: data) else { return nil }
        switch type {
        case "cards":
            guard let cards = rich.cards, !cards.isEmpty else { return nil }
            return rich
        case "table":
            guard let table = rich.table, !table.headers.isEmpty else { return nil }
            return rich
        case "form":
            guard let form = rich.form, !form.fields.isEmpty else { return nil }
            return rich
        default:
            return nil
        }
    }

    /// 未显式提供 modelText 时，生成一段紧凑描述回填给模型，保证协议仍可继续。
    private static func fallbackText(for rich: RichToolContent) -> String {
        switch rich.type {
        case "cards":
            let lines = (rich.cards ?? []).map { card -> String in
                var parts = [card.title]
                if let subtitle = card.subtitle { parts.append(subtitle) }
                if let body = card.body { parts.append(body) }
                return parts.joined(separator: "：")
            }
            return "已返回 \(lines.count) 条卡片：\n" + lines.joined(separator: "\n")
        case "table":
            guard let table = rich.table else { return "已返回表格。" }
            let header = table.headers.joined(separator: " | ")
            let rows = table.rows.map { $0.joined(separator: " | ") }
            return ([header] + rows).joined(separator: "\n")
        case "form":
            return "已向用户展示表单：\(rich.form?.title ?? "")"
        default:
            return "已返回富内容。"
        }
    }
}
