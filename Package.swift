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
        ),
        // P5：WASM 插件运行时。锁定 0.2.0：该版本支持 iOS 12+ / Swift 6.0 tools，
        // 与本项目 iOS 16 部署目标及 CI（Xcode 16.4 / Swift 6.1.2）兼容。
        .package(
            url: "https://github.com/swiftwasm/WasmKit.git",
            exact: "0.2.0"
        ),
        // WasmKit 0.2.0 的 SystemExtras 依赖 swift-system 1.5 的 Stat API；
        // 锁定 1.5.0，避免新版 swift-system 的 API 变更导致编译失败。
        .package(
            url: "https://github.com/apple/swift-system.git",
            exact: "1.5.0"
        )
    ],
    targets: [
        .executableTarget(
            name: "ISH",
            dependencies: [
                .product(name: "MarkdownUI", package: "swift-markdown-ui"),
                .product(name: "WasmKit", package: "WasmKit"),
                .product(name: "SystemPackage", package: "swift-system")
            ],
            path: "Sources/ISHApp"
        )
    ]
)
