//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import Foundation

/// 网络与流式请求错误。统一对外暴露可读文案。
enum APIError: LocalizedError {
    case invalidURL(String)
    case missingAPIKey
    case httpStatus(Int, message: String)
    case malformedSSE(String)
    case jsonEncoding(Error)
    case keychain(OSStatus)
    case unexpectedResponse(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .invalidURL(let url):
            return "API 地址无效：\(url)"
        case .missingAPIKey:
            return "未配置 API 密钥，请先在「设置 → 密钥管理」中添加。"
        case .httpStatus(let code, let message):
            let body = message.trimmingCharacters(in: .whitespacesAndNewlines)
            return "服务返回 \(code)\(body.isEmpty ? "" : "：\(body)")"
        case .malformedSSE(let detail):
            return "流式数据解析失败：\(detail)"
        case .jsonEncoding(let error):
            return "请求序列化失败：\(error.localizedDescription)"
        case .keychain(let status):
            return "钥匙串操作失败（状态码 \(status)）"
        case .unexpectedResponse(let detail):
            return "服务返回了非预期内容：\(detail)"
        case .cancelled:
            return "请求已取消"
        }
    }
}
