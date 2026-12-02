//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import UIKit
import Social
import MobileCoreServices
import UniformTypeIdentifiers

/// Safari / 备忘录等应用的分享扩展：接收文本与链接，写入 App Group，
/// 主 App 回到前台时读取并弹窗确认新建会话草稿。
/// 使用系统提供的撰写界面，用户可在发送前编辑内容。
final class ShareViewController: SLComposeServiceViewController {
    private var sourceURL: String?

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "发送到 ISH"
        placeholder = "输入要发给 ISH 的内容…"
        loadSharedContent()
    }

    /// 从扩展上下文读取文本 / URL / 网页，组合进输入框。
    private func loadSharedContent() {
        guard let items = extensionContext?.inputItems as? [NSExtensionItem] else { return }
        var collected: [String] = []
        for item in items {
            for provider in item.attachments ?? [] {
                // 纯文本
                if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { [weak self] value, _ in
                        if let text = value as? String {
                            self?.appendOnMain(text)
                        }
                    }
                }
                // URL（Safari 分享链接）
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { [weak self] value, _ in
                        if let url = value as? URL {
                            self?.sourceURL = url.absoluteString
                            self?.appendOnMain(url.absoluteString)
                        } else if let string = value as? String {
                            self?.sourceURL = string
                            self?.appendOnMain(string)
                        }
                    }
                }
            }
        }
    }

    private func appendOnMain(_ text: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let current = self.textView.text ?? ""
            self.textView.text = current.isEmpty ? trimmed : current + "\n" + trimmed
        }
    }

    override func isContentValid() -> Bool {
        !(contentText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    override func didSelectPost() {
        let text = contentText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let payload = SharedPayload(
            text: text,
            sourceURL: sourceURL,
            sourceApp: "分享扩展"
        )
        SharedStoreKeys.enqueue(payload)
        extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
    }

    override func configurationItems() -> [Any]! {
        // 不需要额外配置项。
        []
    }
}
