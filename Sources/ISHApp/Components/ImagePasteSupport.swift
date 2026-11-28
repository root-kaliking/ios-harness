//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI
import UIKit

extension ImageAttachment {
    /// 把相册/剪贴板图片压缩为适合上传的 JPEG：限制长边并降质，避免请求体过大。
    static func compressed(
        from image: UIImage,
        maxDimension: CGFloat = 1280,
        quality: CGFloat = 0.72
    ) -> ImageAttachment? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }

        let scale = min(1, maxDimension / max(size.width, size.height))
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: target)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }

        guard let data = resized.jpegData(compressionQuality: quality) else { return nil }
        return ImageAttachment(mimeType: "image/jpeg", data: data)
    }
}
