# ios-harness (ISH)

原生 SwiftUI 开发的 iOS AI Agent 客户端。面向开发者与极客，支持 BYOK 自定义大模型接入、工具调用、远程主机调度、会话持久化、会话导入导出。

> **项目声明**：ISH 是完全独立实现的项目，与 DeepSeek Harness（DSH）、DeepSeek 没有任何从属关系，不是 DSH 的 iOS 移植版本，也未复用其内部实现逻辑。仅在产品体验上对标。

## 技术栈

- 语言 / UI：Swift + SwiftUI，iOS 16+（优先适配 17+）
- 包管理：Swift Package Manager（`Package.swift`），仓库不含 `.xcodeproj` / `project.yml`
- 架构：MVVM，`ObservableObject` 统一兼容 iOS 16
- 持久化（规划）：SwiftData + Keychain（密钥加密存储）
- 网络（规划）：原生 URLSession，SSE 流式对话，OpenAI 兼容 / Anthropic Messages 双协议
- 依赖：仅 MarkdownUI（MIT，用于 Markdown 渲染与代码高亮）

## 工程结构

```
.
├── Package.swift                 # SwiftPM 清单（iOS 16 基线）
├── Sources/ISHApp/
│   ├── ISHApp.swift              # @main 入口
│   ├── AppState.swift            # 应用级状态 / 主题 / 模型预设 / 系统提示词
│   ├── Models/                   # 数据模型（struct，后续接 SwiftData）
│   │   ├── ChatModels.swift      # 会话 / 消息 / 分支
│   │   ├── ModelPreset.swift     # 模型预设 / API 协议
│   │   ├── ToolDefinition.swift  # 工具定义
│   │   └── PromptTemplate.swift  # 快捷指令模板
│   ├── Services/                 # 网络与存储
│   │   ├── APIError.swift        # 统一错误类型
│   │   ├── SSEParser.swift       # 原生 SSE 解析器（零依赖）
│   │   ├── LLMProvider.swift     # OpenAI / Anthropic 双协议适配
│   │   ├── ChatService.swift     # URLSession 流式请求 + 取消
│   │   └── KeychainStore.swift   # Keychain 密钥存储
│   ├── ViewModels/
│   │   └── ChatViewModel.swift   # 流式追加 / 停止 / 撤销 / 分支重生成
│   └── Views/                    # 8 个页面
│       ├── LaunchView.swift      # 启动页
│       ├── SessionListView.swift # 会话列表
│       ├── ChatView.swift        # 对话详情（Markdown / 流式 / 重新生成）
│       ├── ModelConfigView.swift # 模型配置
│       ├── KeyManagementView.swift # 密钥管理
│       ├── ToolEditorView.swift  # 工具定义编辑
│       ├── SettingsView.swift    # 全局设置
│       └── AboutView.swift       # 关于项目
└── .github/workflows/build.yml   # GitHub Actions：编译 + 签名打包 IPA
```

## 构建

本地开发：用 Xcode 打开 `Package.swift`，选择 `ISH` scheme 运行到模拟器或真机。

CI 打包：`.github/workflows/build.yml` 在 macOS runner 上执行 `swift build` 验证编译；配置签名 Secrets 后，会在临时目录生成工程并导出 IPA（临时工程不入库）。所需 Secrets：

| Secret | 说明 |
|---|---|
| `SIGNING_CERT_P12_BASE64` | 开发证书 p12 的 base64 |
| `SIGNING_CERT_PASSWORD` | p12 密码 |
| `PROVISIONING_PROFILE_BASE64` | 描述文件 base64 |
| `PROVISIONING_PROFILE_UUID` | 描述文件 UUID |
| `DEVELOPMENT_TEAM` | 开发者 Team ID |

## 开发阶段

1. ✅ 页面骨架
2. ✅ 对话流式接口（当前）：原生 SSE 流式、双协议、停止生成、撤销、分支重生成、Keychain
3. 会话持久化（SwiftData）
4. 模型配置增强
5. 工具调用
6. 导入导出、关于页等附属功能

## 对话流式接口说明

- **零依赖 SSE**：`URLSession.bytes(for:)` + 自研 `SSEParser`，支持 `data/event/id`、注释心跳、多行 data。
- **双协议**：OpenAI 兼容（`/v1/chat/completions`）与 Anthropic Messages（`/v1/messages`），由 `LLMProvider` 抽象，新增协议只需实现一个 provider。
- **配置**：API 地址、模型名、协议、连接/读取超时、自定义请求头均可在模型配置页编辑；密钥从 Keychain 读取，仅存引用名。
- **交互**：逐 token 追加、打字指示、"停止生成"真正中断底层网络任务；撤销删除最后一轮；重新生成保留旧回复并新建分支 ID。
- **前置条件**：需先在「密钥管理」添加密钥，并在「模型配置」把预设的密钥引用指向它、填好 API 地址与模型名。

## 许可证

MIT License © 2026 ISH Contributors
