# ISH WASM ABI 演示模块

一个用 Rust `no_std` 编写的最小 WebAssembly 模块，演示如何为 ISH 编写 P5 WASM 工具插件。
它统计输入 JSON 的字节数与其中可转大写的 ASCII 小写字母数，按 P4 的 `ishRich` 约定输出富结果表格。

## 编译

```bash
rustup target add wasm32-unknown-unknown
cargo build --release --target wasm32-unknown-unknown
# 产物：target/wasm32-unknown-unknown/release/ish_wasm_demo.wasm（约 1 KB）
base64 -w0 target/wasm32-unknown-unknown/release/ish_wasm_demo.wasm
```

把得到的 base64 填入插件清单工具的 `wasmBase64` 字段即可（参见 `data/example-plugin.json` 的 `wasm_byte_stats`）。

## ISH WASM ABI

宿主 `Sources/ISHApp/Services/WasmExecutor.swift` 与模块的约定：

| 项目 | 约定 |
| --- | --- |
| 内存 | 模块导出名为 `memory` 的线性内存 |
| 输入分配 | 可选导出 `allocate(size:i32)->i32`，宿主调用它获得输入缓冲区指针；没有则写 offset 0 |
| 工具入口 | 导出函数（默认名 `run`，清单 `wasmExportName` 可改），签名 `(ptr:i32, len:i32)->i64` |
| 返回值 | i64 高 32 位 = 结果指针，低 32 位 = 结果长度，宿主据此从内存读回 UTF-8 文本 |
| 输入内容 | 宿主把工具调用参数序列化为 JSON 写入内存 |
| 沙盒 | 仅纯内存计算；宿主不注入文件/网络能力，模块无法访问系统资源 |
| 超时 | 宿主侧 continuation + 超时返回（WasmKit 无法中断同步执行） |

## 富结果

模块返回的文本若为合法 JSON 且含 `ishRich`，会被 `RichResultParser` 解析并在 UI 渲染为卡片/表格/表单；
否则按纯文本回填给模型。本演示返回包裹式富结果：

```json
{
  "modelText": "给模型的文本",
  "ishRich": { "type": "table", "title": "...", "headers": [], "rows": [] }
}
```

## 安全

WASM 与 JavaScript 脚本一样受「显式授权」门控：安装含脚本/WASM 的插件后，须在插件详情开启「允许执行脚本」，
工具才会暴露给模型。请仅运行信任来源的模块。
