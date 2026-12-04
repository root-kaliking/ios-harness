//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI

/// JIT 状态与 LiveContainer 官方开启引导页。
///
/// 依据 LiveContainer 官方文档（livecontainer.github.io/docs/guides/jit-support）：
/// 用 Launch with JIT + JIT enabler（iOS 26+ 为 StikDebug）开启；iOS 26 A15+/M2+
/// 还需为 App 选择 JIT launch Script（universal.js）。
struct JITGuideView: View {
    @State private var status: JITRuntimeStatus = .interpreter

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: status.symbol)
                        .font(.title2)
                        .foregroundStyle(status == .jitActive ? Color.green : Color.orange)
                        .frame(width: 34)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(status.title)
                            .font(.headline)
                        Text(status.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)

                Button {
                    status = JITDetectionService.currentStatus()
                } label: {
                    Label("重新检测", systemImage: "arrow.triangle.2.circlepath")
                }
            } header: { Text("当前状态") } footer: {
                Text("状态由 codesign 标志 CS_DEBUGGED 实时读取（与 LiveContainer 官方一致）；开启 JIT 后回到本页点「重新检测」刷新。")
            }

            Section {
                Text("ISH 通过 LiveContainer 运行时，可用其官方 JIT 机制加速 JavaScriptCore 插件脚本。按以下步骤设置：")
                    .font(.subheadline)

                step(1, "LiveContainer → 设置 → JIT → 选择 JIT Enabler：iOS 26+ 选「StikDebug」；iOS 15～18 可选 SideStore / JitStreamer-EB。")

                step(2, "按官方方式配置 StikDebug：导入配对文件（pairing file），并确保 LocalDevVPN 已开启。")

                step(3, "在 LiveContainer 长按 ISH → 设置 → 打开「Launch with JIT」。")

                step(4, "iOS 26+ 且 A15+/M2+ 设备：同一菜单里点「select JIT launch Script」，选 LiveContainer 内置的通用脚本 universal.js。")

                step(5, "点运行，由 StikDebug 附加 JIT；回到本页点「重新检测」确认状态为「JIT 已启用」。")
            } header: { Text("LiveContainer 开启 JIT（官方支持）") } footer: {
                Text("StikDebug 是按 PID 附加的通用调试器，不限于特定 App；多任务窗口中的 App 需带 PID 附加能力的 enabler（StikDebug 支持）。")
            }

            Section {
                Text("• 未开启 JIT 不影响任何脚本功能，JavaScriptCore 自动降级为解释模式，仅计算密集型脚本较慢。\n\n• iOS 26 起 JIT 收紧，A15+/M2+ 设备必须配 JIT 脚本；未配或附加失败则维持解释器模式。\n\n• 每次重启设备、强关 App 后需重新开启 JIT；宿主（SideStore/LiveContainer）仍需按需续签。\n\n• 只从 LiveContainer 官方 GitHub 获取 IPA 与脚本，第三方构建可读容器内数据（含 Keychain 中的 API Key）。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: { Text("注意事项") }

            Section {
                Link(destination: URL(string: "https://livecontainer.github.io/docs/guides/jit-support")!) {
                    Label("打开 LiveContainer 官方 JIT 文档", systemImage: "safari")
                }
            }
        }
        .navigationTitle("JIT 与脚本加速")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { status = JITDetectionService.currentStatus() }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number).")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.accentColor)
            Text(text)
                .font(.subheadline)
            Spacer(minLength: 0)
        }
    }
}

#Preview {
    NavigationStack {
        JITGuideView()
    }
}
