# ios-harness (ISH)

原生 SwiftUI 开发的 iOS AI Agent 客户端。面向开发者与极客，支持 BYOK 自定义大模型接入、工具调用、远程主机调度、会话持久化、会话导入导出。

> **项目声明**：ISH 是完全独立实现的项目，与 DeepSeek Harness（DSH）、DeepSeek 没有任何从属关系，不是 DSH 的 iOS 移植版本，也未复用其内部实现逻辑。仅在产品体验上对标。

## 技术栈

- 语言 / UI：Swift + SwiftUI，iOS 16+（优先适配 17+）
- 包管理：Swift Package Manager（`Package.swift`），仓库不含 `.xcodeproj` / `project.yml`
- 架构：MVVM，`ObservableObject` 统一兼容 iOS 16
- 持久化（规划）：SwiftData + Keychain（密钥加密存储）
- 网络（规划）：原生 URLSession，SSE 流式对话，OpenAI 兼容 / Anthropic Messages 双协议
- 依赖：MarkdownUI（MIT，Markdown 渲染）、WasmKit + swift-system（WASI 回退沙箱）、内嵌 iSH ARM64 内核（GPLv3，见 `deps/ish`，用于真 Linux 引擎）

## 工程结构

```
.
├── Package.swift                 # SwiftPM 清单（iOS 16 基线）
├── Sources/ISHApp/
│   ├── ISHApp.swift              # @main 入口
│   ├── AppState.swift            # 应用级状态 / 主题 / 模型预设 / 系统提示词
│   ├── Models/                   # 数据模型（struct，后续接 SwiftData）
│   │   ├── ChatModels.swift      # 会话 / 消息 / 分支
│   │   ├── TokenUsage.swift      # token 用量与跨事件收集器
│   │   ├── ModelPreset.swift     # 模型预设 / API 协议 / 上下文窗口
│   │   ├── ToolDefinition.swift  # 工具定义
│   │   └── PromptTemplate.swift  # 提示词模板
│   ├── Persistence/              # 持久化（双轨：iOS 17+ SwiftData / iOS 16 JSON）
│   │   ├── StoreProtocol.swift   # 统一存储协议 + 工厂
│   │   ├── SwiftDataSchema.swift # @Model 实体 + VersionedSchema/迁移计划骨架
│   │   ├── SwiftDataStore.swift  # iOS 17+ 实现
│   │   ├── JSONFileStore.swift   # iOS 16 fallback
│   │   └── SessionExportDocument.swift # 版本化 JSON 导入导出
│   ├── Services/                 # 网络、密钥与工具执行
│   │   ├── APIError.swift        # 统一错误类型
│   │   ├── SSEParser.swift       # 原生 SSE 解析器（零依赖）
│   │   ├── LLMProvider.swift     # OpenAI / Anthropic 双协议适配（含 tool_calls 解析与多模态）
│   │   ├── ChatService.swift     # URLSession 流式请求 + 取消
│   │   ├── ToolExecutor.swift    # 工具执行器：本地内置工具 + 远程 HTTP 调度
│   │   ├── CacheManager.swift    # 缓存统计与清理
│   │   ├── TokenEstimator.swift  # token 估算 / 上下文裁剪策略
│   │   ├── PricingService.swift  # 计价规则 / 用量账本 / 费用估算
│   │   ├── PriceCatalogService.swift # 每日价格目录：下载 / 缓存 / 节流
│   │   ├── LogService.swift      # 分级日志：内存缓冲 + 落盘 + 导出
│   │   ├── CrashReporter.swift   # 异常 / 信号崩溃捕获
│   │   └── KeychainStore.swift   # Keychain 密钥存储
│   ├── Components/               # 可复用视图组件
│   │   ├── CodeBlockView.swift   # 代码块：语言标签 + 一键复制
│   │   ├── ImagePasteSupport.swift # 图片压缩为附件
│   │   ├── ShareSheet.swift      # 系统分享面板（文件导出）
│   │   └── ViewModifiers.swift   # SwiftUI 兼容包装
│   ├── ViewModels/
│   │   └── ChatViewModel.swift   # 流式追加 / 停止 / 撤销 / 分支重生成与切换
│   └── Views/                    # 页面
│       ├── LaunchView.swift      # 启动页
│       ├── SessionListView.swift # 会话列表
│       ├── ChatView.swift        # 对话详情（Markdown / 流式 / 用量条）
│       ├── ModelConfigView.swift # 模型配置
│       ├── KeyManagementView.swift # 密钥管理
│       ├── ToolEditorView.swift  # 工具定义编辑
│       ├── PromptLibraryView.swift # 提示词库管理
│       ├── UsageViews.swift      # 用量统计 / 计价规则 / 价格目录
│       ├── LogViewer.swift       # 诊断日志 / 崩溃报告查看与导出
│       ├── SettingsView.swift    # 全局设置
│       └── AboutView.swift       # 关于项目
├── data/model_prices.json        # 每日更新的模型价格目录（由 CI 生成）
├── scripts/fetch_prices.py       # 价格抓取与归一化脚本（零依赖）
└── .github/workflows/
    ├── build.yml                 # GitHub Actions：编译 + 签名打包 IPA
    └── update-prices.yml         # GitHub Actions：每日更新价格目录
```

## 构建

本地开发：用 Xcode 打开 `Package.swift`，选择 `ISH` scheme 运行到模拟器或真机。

CI 打包：`.github/workflows/build.yml` 在 macOS runner（`macos-26`，默认 Xcode 26 / iOS 26 SDK）上用 xcodegen 在临时目录生成无签名工程，再用 `xcodebuild archive`（iOS SDK）编译验证并产出裸包，移除 `_CodeSignature` 后用 `ldid -S` 伪签名，打包为不依赖 Apple 证书的 IPA（临时工程不入库）。deployment target 固定 iOS 16，产物同时兼容 TrollStore 与 LiveContainer 两种侧载方式。

**构建缓存**：iSH 静态库（约 1.2 MB，需编译 97 个 C 对象）与 Alpine rootfs（约 8 MB）均由 `actions/cache` 缓存，命中后跳过编译直接复用。缓存键分别绑定 iSH 子模块 commit + 构建脚本 hash、Alpine 版本 + 脚本 hash——源码或脚本变化会自动失效重编。日常提交只需重新编译 SwiftUI 层，CI 时间显著缩短。

> 说明：不使用 `swift build` 验证编译——App 依赖 UIKit（iOS-only），SwiftPM 在 macOS 主机上按 macOS 平台编译会失败；编译验证统一由 `xcodebuild archive` 完成。工程固定 Swift 5 语言模式、关闭 WMO，规避 Xcode 16 下 SwiftUI 重载歧义误报。

**无需 Apple 开发者证书或描述文件，也不需要配置任何 Secrets。** 推送到 `main` 或手动触发 workflow 后，在 Actions 页面下载 `ISH-TrollStore-<sha>` 产物即可。

价格自动更新：`.github/workflows/update-prices.yml` 每天 UTC 02:17（北京时间 10:17）运行 `scripts/fetch_prices.py`，从 OpenRouter 公开 API 拉取各厂商模型定价（失败时回退 LiteLLM），归一化为「美元/百万 token」写入 `data/model_prices.json`；价格无变化则不产生提交。使用仓库自带 `GITHUB_TOKEN`，无需额外配置。也可在 Actions 页面手动触发。

### 安装（两条路径，产物通用）

CI 产出的 IPA 是 `ldid` 伪签裸包，**同一份文件可用于 TrollStore 或 LiveContainer**：

- **TrollStore**（永久免签、原生性能，首选）：适用于 TrollStore 支持的 iOS 版本（约 iOS 14.0～17.0，以设备实际支持为准）。把 IPA 导入 TrollStore，由其安装即可。
- **LiveContainer**（iOS 26 等新系统）：TrollStore 依赖的 CoreTrust 漏洞在 iOS 17.0.1 被修复，iOS 18/26 无法使用。这些设备用 **LiveContainer + SideStore**（或 LiveContainer 内置 SideStore 版）运行本 IPA：
  1. 先从 LiveContainer 官方 GitHub Releases 安装宿主（独立版需 SideStore 0.6.2+ / AltStore 2.2.1+，也可直接用内置 SideStore 的合体版），**只从官方来源下载**——第三方闭源构建可读容器内所有数据（含 Keychain）。
  2. 在 LiveContainer 中导入本 IPA 并启动。
  3. JIT 模式（iOS 26 以下可用）：开启 JIT 后绕过代码签名，无需给 IPA 签名；iOS 26 起 codesign 旁路收紧，改用 **JIT-Less 模式**，导入 SideStore/AltStore 证书或用付费账号的 `.p12` 给容器内 App 签名。
  4. 免费 Apple ID 的宿主每 7 天需续签（SideStore 自动化）；容器内 App 不单独占用 3 App / 10 App ID 配额。

> 脚本引擎说明：主 App 带 `dynamic-codesigning` entitlement 用于 JavaScriptCore JIT。iOS 上 `allow-jit` 权限永不授予，JIT 条件是进程处于被调试状态（codesign flag `CS_DEBUGGED`）。「设置 → 诊断 → 脚本引擎」用 `csops` 读 `CS_DEBUGGED`（与 LiveContainer 官方一致，失败回退 `sysctl(P_TRACED)`）**实时检测**真实状态，并可进入引导页。
>
> **在 LiveContainer 中开启 JIT（官方支持）**：① 设置 → JIT → 选 JIT Enabler（iOS 26+ 选 StikDebug，配置配对文件 + LocalDevVPN；iOS 15～18 可选 SideStore / JitStreamer-EB）；② 长按 ISH → 设置 → 打开 **Launch with JIT**；③ iOS 26+ 且 A15+/M2+ 设备还需点 **select JIT launch Script** 选内置的 **universal.js**；④ 运行后回本页点「重新检测」。StikDebug 按 PID 附加、不限于特定 App，多任务窗口同样支持。未开启 JIT 时自动降级解释器，插件脚本功能不受影响，仅计算密集型任务变慢。详见 `Sources/ISHApp/Views/JITGuideView.swift` 与 [LiveContainer 官方 JIT 文档](https://livecontainer.github.io/docs/guides/jit-support)。

> 液态玻璃：iOS 26+ 设备上，液态玻璃风格使用系统原生 `.glassEffect()`；iOS 16～25 设备使用材质 + 高光描边手写还原。详见下方「首次启动 UI 风格选择」。

## 开发阶段

1. ✅ 页面骨架
2. ✅ 对话流式接口：原生 SSE 流式、双协议、停止生成、撤销、分支重生成、Keychain
3. ✅ 会话持久化 + 导入导出：双轨存储、VersionedSchema/迁移计划、会话增删改查归档、版本化 JSON 导入导出
4. ✅ 模型配置增强：多预设增删改切、超时、自定义请求头、密钥引用
5. ✅ 工具调用 + 远程调度：function calling 解析、多轮执行闭环、本地内置工具、远程 HTTP 调度、风险提示
6. ✅ 其他附属功能：分支切换 UI、会话批量操作、代码块一键复制、粘贴图片、清除缓存
7. ✅ 效率增强：Token 用量与费用估算、上下文窗口裁剪、提示词库自定义管理
8. ✅ 价格自动化：CI 每日抓取各厂商模型价格提交回仓库，App 启动时带节流拉取更新本地价目表
9. ✅ 诊断与日志（当前）：分级日志、异常/信号崩溃捕获、设置页查看导出分享

## 持久化说明

- **双轨存储**：iOS 17+ 用 SwiftData（`@Model` 实体 + `ISHMigrationPlan`），iOS 16 用 Codable JSON 文件；上层统一 `SessionStoring` 协议，业务代码无感知。
- **数据安全**：API 密钥只存 Keychain，不进入 SwiftData，也不包含在导出文件中。
- **导入导出**：导出带 schema 版本号的 JSON，走系统分享面板；导入走文件选择器，按 id 去重追加，版本过高会拒绝。
- **迁移**：`ISHSchemaV1` 为初始版本；后续结构变更新增 `VersionedSchema` 并在 `ISHMigrationPlan.stages` 登记轻量迁移。

## 对话流式接口说明

- **零依赖 SSE**：`URLSession.bytes(for:)` + 自研 `SSEParser`，支持 `data/event/id`、注释心跳、多行 data。
- **双协议**：OpenAI 兼容（`/v1/chat/completions`）与 Anthropic Messages（`/v1/messages`），由 `LLMProvider` 抽象，新增协议只需实现一个 provider。
- **配置**：API 地址、模型名、协议、连接/读取超时、自定义请求头均可在模型配置页编辑；密钥从 Keychain 读取，仅存引用名。
- **交互**：逐 token 追加、打字指示、"停止生成"真正中断底层网络任务；撤销删除最后一轮；重新生成保留旧回复并新建分支 ID。
- **前置条件**：需先在「密钥管理」添加密钥，并在「模型配置」把预设的密钥引用指向它、填好 API 地址与模型名。

## 工具调用说明

- **闭环流程**：模型在流中返回 `tool_calls` → 逐条执行 → 以 `role: tool` 消息回填上下文 → 发起下一轮请求；最多 8 轮，防止循环调用。中间状态在对话页以工具卡片展示。
- **双协议**：OpenAI 兼容解析 `delta.tool_calls`（分片按 index 拼接）；Anthropic 解析 `content_block_start` 的 `tool_use` 与 `content_block_delta` 的 `input_json_delta`。历史消息回填时按各自协议生成 `tool_calls` / `tool_result`。
- **本地工具**：内置只读、无副作用的 `get_current_time`、`echo`；工具名须与 `ToolExecutor` 的实现一致，未实现的调用会返回明确的失败结果。
- **远程调度**：在工具编辑页把来源设为「远程调度」，填写 endpoint（仅 http/https）、方法、请求头、超时。请求体为 `{"arguments": …}`，GET 时参数附加到 URL query；响应优先按 JSON 原文回传给模型（截断 16KB）。
- **风险提示**：远程工具会向外部主机发起请求并携带模型生成的参数。工具列表页与详情页均有显著警告，执行结果在对话中可审阅。请仅配置可信主机，切勿指向可执行任意命令的公开服务。
- **开关生效**：只有「启用」的工具才会加入 `tools` 声明；关闭的工具不会暴露给模型。

## 插件系统说明

ISH 的插件是**声明式清单**（`ish-plugin` JSON，纯数据），不含可执行代码实体；插件贡献在读取时按会话作用域动态合并，卸载零副作用。分五个能力层级递进：

- **P0 声明式插件**：清单可贡献本地工具（引用内置 `ToolExecutor` 注册表）、远程工具（HTTP 调度）、快捷指令模板与系统提示词片段。支持随 App 内置、本地 JSON/文件导入、`ish://plugin` 链接安装；按 `manifest.id` 去重升级，会话级可单独开关。
- **P1 在线市场**：`data/plugin_index.json` 索引随 App 发布并缓存，App 启动/每小时检查更新（24h 节流）；在线条目内嵌完整清单，安装前展示能力声明。
- **P2 脚本工具**：`source: script` 的工具在 JavaScriptCore 独立沙盒执行，约定全局 `run(args)`。基础桥接 `ish.log/now/uuid/base64Encode/base64Decode`；**默认不授权**，须在插件详情显式开启。主 App 用 JIT entitlement（`dynamic-codesigning`）声明，TrollStore 开启 JIT 后 JSCore 走 JIT，否则自动降级解释器，功能不受影响。
- **P3 能力扩展（Hooks / 上下文 / 权限）**：
  - **事件钩子**：`hooks` 声明在 `on_session_create / on_user_message / on_before_request / on_tool_result / on_assistant_message / on_error` 六个节点执行，可纯观察、返回 `replace` 改写文本，或返回 `appendSystem` 追加系统提示词。后端为脚本或远程 HTTP。
  - **上下文提供者**：`contextProviders` 声明 `@trigger`，对话框输入 `@` 可插入剪贴板、日期、脚本或远程返回的动态内容（以引用块标注来源）。内置 `@clipboard`、`@date`。
  - **能力权限**：`permissions`（沙箱文件 `file_system` / 网络 `network` + `networkDomains` 白名单 / 剪贴板 / 分享 / 偏好存储）默认全部关闭，安装后逐项授权；脚本桥接按已授予集合注入 `ish.fs/net/clipboard/share/defaults`，未授权函数不存在。
- **P4 富结果 / MCP / 服务共享**：
  - **富工具结果**：脚本/远程工具返回含 `ishRich` 的 JSON（或直写 `{type: cards|table|form}`），UI 渲染为卡片/表格/表单，按钮与表单提交把文本回填输入框由用户确认，纯文本 `modelText` 仍回填模型。
  - **MCP 工具**：`source: mcp` 通过 JSON-RPC 2.0 `tools/call` 调用外部 MCP Server（Streamable HTTP，支持 SSE 响应），端点/请求头复用远程字段，`mcpToolName` 指定远端工具名。
  - **插件服务**：`services` 暴露可复用服务，其他插件脚本用 `ish.service.call(name, argsJSON)` 跨插件调用，调用深度上限 4 层防递归；脚本类服务需授权。
- **P5 WASM 运行时**：`source: wasm` 用 WasmKit 在隔离线性内存执行 WebAssembly 模块（Rust/Go/AssemblyScript 编译产物），`wasmBase64` 内联模块、`wasmExportName` 指定导出函数。**ISH WASM ABI**：模块导出 `memory` 与目标函数，签名 `(ptr:i32, len:i32) -> i64`（高 32 位结果指针、低 32 位长度）；可选导出 `allocate(size)->i32` 分配输入缓冲，否则写入 offset 0；可选导入 `env.log(ptr,len)` 输出日志。WASM 无文件/网络能力，同样纳入脚本执行授权。可运行的最小示例见 `examples/wasm-demo`（Rust `no_std`，约 1 KB，含端到端 ABI 验证说明），其编译产物已内联进 `data/example-plugin.json` 的 `wasm_byte_stats` 工具。

- **ISH 内嵌 Linux 引擎（真 Linux）**：把开源项目 [iSH](https://github.com/ish-app/ish) 的 ARM64 内核（`OpenMinis/ish-arm64`）作为静态库**真正内嵌**进 App，让 AI 在一个真实的 Alpine Linux 里操作——可 `apk add python3 / nodejs / npm` 安装任意软件包，支持多进程、shell 管道、后台任务与文件持久化。这是与 DSH 无关的独立实现。
  - **引擎层（GPLv3）**：CI 在 Apple Silicon runner 上把 iSH 内核交叉编译为 iOS 静态库（`libish.a` / `libish_emu.a` / `libfakefs.a`），经 Objective-C 桥接层 `Sources/ISHBridge` 暴露 boot 与 `/bin/sh -c` 执行接口给 SwiftUI。
  - **根文件系统**：rootfs 为 Alpine minirootfs 3.21 aarch64，CI 用 iSH 的 `fakefsify` 转成 fakefs 格式（`data/` + `meta.db`）后以未压缩 tar 打包进 App。首次启动由纯 Swift 解包到 `Documents/.ish-rootfs/`，可写、可 `apk add`、跨会话持久化。含引擎静态库与 rootfs 的 TrollStore IPA 约 7.5 MB。
  - **执行**：设置 →「ISH Linux 引擎」→「Linux 终端」可手动执行（逐行流式输出）；AI 侧需在插件页授权内置「ISH Linux 沙箱」插件后才获得 `linux_exec` 工具。设置页可切换「使用内嵌真 Linux 引擎」，关闭则回退到轻量 WASI 沙箱。破坏性命令（`rm -rf /`、`mkfs`、`dd` 等）被安全策略拒绝。
  - **回退层（MIT/Apache）**：`ishcore.wasm` 是 wasi-sdk 从 C 源码真实编译的 coreutils（`echo/pwd/ls/cat/mkdir/touch/rm/wc/head/date/env/uname/help`），WasmKit WASI Preview 1 运行时提供 POSIX 语义。WASI 无 fork/exec，仅作真引擎不可用时的兜底。
  - **许可变更（重要）**：内嵌 iSH 使分发后的 ISH App **整体遵循 GPLv3**（iSH 为 GPLv3，静态链接的衍生作品须同许可分发）。原 MIT 部分继续保留其声明，见根目录 `LICENSE`（本项目）与 `LICENSE-ISH-GPLv3`（内嵌引擎）。源码中 iSH 子模块位于 `deps/ish`（GPLv3），CI 构建脚本会拉取其源码。TrollStore 侧载分发不受影响，但须遵守 GPLv3 的源码开放义务。
- **安全模型**：脚本/WASM/Linux 默认不授权，能力权限逐项开启，网络请求限定白名单域名；恶意或死循环代码仍可能占用后台线程至超时，**只导入可信来源**。所有执行结果在对话中可审阅。

## 会话增强说明

- **代码块复制**：通过 MarkdownUI 的 `markdownBlockStyle(\.codeBlock)` 自定义渲染，代码块顶部显示语言标签与「复制」按钮，复制内容为原始代码文本。
- **图片消息**：输入栏左侧的图片按钮从系统剪贴板读取图片，按长边 1280、JPEG 0.72 压缩后作为附件发送，可预览与逐张移除。请求时 OpenAI 用 `image_url` 内嵌 data URI，Anthropic 用 `image` + base64 source；气泡中显示缩略图。
- **分支切换**：每条 assistant 回复记录 `replyToID` 归属到具体用户消息。重新生成不会删除旧回复，而是新增一条分支；气泡下方显示 `1/N` 切换器。请求上下文只包含当前选中的分支，避免多分支内容重复进入模型。
- **批量操作**：会话列表菜单进入选择模式，支持全选、批量归档/取消归档、批量删除（二次确认）。
- **清除缓存**：设置页显示缓存占用，可清除 `URLCache` 网络缓存与临时导出文件，不触碰会话、模型配置与 Keychain。
- **首次启动 UI 风格选择**：第一次打开 App Logo 动画后会进入风格选择页，可在「经典 UI」与「液态玻璃」间二选一，卡片内用对应风格实时渲染迷你预览。选择写入 `UserDefaults` 并注入全局环境，随时可在「设置 → 外观 → 界面风格」更改。
  - **液态玻璃视觉**：iOS 26+ 用系统原生 `.glassEffect()` / `Glass.tint()`；iOS 16～25 通过 `#available` 降级到多层手写还原（通透材质 + **斜向镜面光带** + 顶部聚光 + 上亮下暗的**边缘聚光描边** + 内外双描边厚度感 + 柔和阴影）。玻璃元素背后垫一层**彩色光晕氛围背景**，材质折射色块呈现真实通透感。
  - **应用面**：TabView 原生玻璃栏、会话列表玻璃卡片与搜索栏、聊天助手气泡、消息输入框与输入区底板、批量操作栏、卡片容器与按钮、设置页氛围背景。切换模式后主界面一眼可辨。
  - **形变动画**：iOS 26+ 风格选择页用 `GlassEffectContainer` + `glassEffectID` + `@Namespace` 实现选中徽章在两张卡片间的**融合形变（morphing）**，iOS 16～25 降级为普通弹簧动画。
  - 玻璃只用于导航/控件层与卡片容器，文字始终在主背景之上保证可读性。deployment target 固定 iOS 16，在 Xcode 26 / iOS 26 SDK 下正常编译。

## 用量与效率说明

- **Token 用量**：OpenAI 兼容协议通过 `stream_options.include_usage` 在末帧取 usage；Anthropic 从 `message_start` 取 `input_tokens`、从 `message_delta` 取累计 `output_tokens`。两种协议的用法统一按字段取最大值合并。每条 assistant 消息记录自身 token，全局账本累计请求次数与输入/输出 token（设置 → 用量与费用可查看/重置）。
- **费用估算与每日价格目录**：三级单价来源，命中优先级为「自定义 > 每日价格目录 > 内置参考价」，同组内取最具体（最长）的模型名关键字。目录由 CI 每天从 OpenRouter 公开 API 抓取并归一化（约 450 个模型，含 OpenAI/Anthropic/Google/DeepSeek/通义/Kimi/智谱/腾讯等），提交到 `data/model_prices.json`；App 启动、回到前台、以及运行中每小时检查一次，距上次成功同步满 24 小时才拉取，结果缓存到本地。网络不可用时沿用缓存，无缓存则用内置价。设置页「每日价格目录」可查看来源/模型数/同步时间、开关自动更新或手动刷新。对话页底部显示本会话用量与估算费用。**价格仅为本地估算，实际账单以服务商为准。**
- **上下文窗口**：每个模型预设可配置上下文窗口大小（默认 128k）。设置页提供四档裁剪策略（关闭/保守/均衡/激进），按字符启发式估算 token，超限则从最早的 message 开始丢弃，始终保留最后一条用户消息及其后续。触发裁剪时对话页顶部会提示省略的条数。估算偏保守，宁可提前裁剪也不超窗口。
- **提示词库**：输入框上方的快捷模板来自「设置 → 提示词库」，可新增/编辑/删除；内置模板可改内容但不可删，删除后可用「恢复内置」找回。模板库随双轨存储持久化。

## 诊断与日志说明

- **日志**：`LogService` 分级记录（DEBUG/INFO/WARN/ERROR），内存保留最近 1200 条供即时查看，落盘为纯文本 `Application Support/ISH/Logs/app.log`（上限 2 MB，超出保留后半段）。已在 App 启动、模型请求、工具执行、价格同步、数据加载等路径埋点。**只记录事件元信息，不含会话正文与 API 密钥。**
- **崩溃捕获**：`CrashReporter` 在 `ISHApp.init` 最早时机安装，捕获未捕获异常（`NSSetUncaughtExceptionHandler`）与常见 fatal signal（SIGABRT/SEGV/BUS/FPE/ILL/TRAP），信号处理器只用 POSIX 写文件并保留地址堆栈，写入 `crashes.log`。属尽力而为，不覆盖系统看门狗 / OOM 杀进程。
- **查看与导出**：设置 → 诊断日志与崩溃报告，可分页浏览应用日志（按级别筛选）与崩溃堆栈，一键清空，并通过系统分享面板导出整份诊断日志（纯文本，含日志与崩溃报告）。导出的文件请检查后再分享。

## 许可证

本项目原创部分采用 MIT License © 2026 ISH Contributors（见 `LICENSE`）。

App 内嵌了 `deps/ish`（iSH ARM64 内核，OpenMinis/ish-arm64，GPLv3），静态链接后的分发产物**整体按 GPLv3 提供**，内嵌引擎许可声明见 `LICENSE-ISH-GPLv3`。保留原 MIT 声明不改变 GPLv3 分发的源码开放义务；CI 构建脚本会拉取 `deps/ish` 源码，其原始仓库公开可获取。
