// swift-tools-version: 5.9
//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import PackageDescription

let package = Package(
    name: "ISH",
    platforms: [
        .iOS(.v16)
    ],
    products: [
        .executable(name: "ISH", targets: ["ISH"])
    ],
    dependencies: [
        .package(
            url: "https://github.com/gonzalezreal/swift-markdown-ui",
            from: "2.4.1"
        )
    ],
    targets: [
        .executableTarget(
            name: "ISH",
            dependencies: [
                .product(name: "MarkdownUI", package: "swift-markdown-ui")
            ],
            path: "Sources/ISHApp"
        )
    ]
)
