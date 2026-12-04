//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI

/// JIT 状态与 StikDebug 引导页。
/// 说明真实 JIT 状态、iOS 为何需要外部调试器、以及如何尝试用 StikDebug 开启。
/// 关键：App 无法自行开启 JIT，只能提示用户用外部工具附加调试器。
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
                Text("状态由系统 `P_TRACED` 标志实时读取；开启 JIT 或关闭调试器后回到本页点「重新检测」即可刷新。")
            }

            Section {
                Text("JavaScriptCore 的 JIT 需要进程处于调试状态（iOS 不会授予 `allow-jit` 权限）。App 无法自行开启，需借助外部调试工具附加。")
                    .font(.subheadline)

                VStack(alignment: .leading, spacing: 10) {
                    step(1, "安装 StikDebug（从官方 AltStore 源或 GitHub 获取），并用 SideStore/AltStore 侧载。")
                    step(2, "用 iLoader 导入配对文件（pairing file）到 StikDebug；iOS 26 还需在 StikDebug 的 Scripts 里准备 JIT 脚本。")
                    step(3, "开启 LocalDevVPN，打开 StikDebug，在应用列表里选择 ISH 点启用 JIT。")
                    step(4, "完全退出 ISH 再从 StikDebug 启动；回到本页点「重新检测」确认状态。")
                }
                .padding(.vertical, 4)
            } header: { Text("用 StikDebug 开启（可选）") }

            Section {
                Text("• StikDebug 官方支持列表主要覆盖 UTM / MeloNX 等模拟器，ISH 不在列；能否成功取决于设备与系统版本，不保证可用。\n\n• iOS 26 起 JIT 进一步收紧，多数 App 只能走 JIT-Less，ISH 大概率只能以解释器模式运行。\n\n• 每次重启设备、强关 App 后需重新开启；免费账号的宿主仍需 7 天续签。\n\n• 未开启 JIT 不影响任何脚本功能，仅计算密集型脚本执行较慢。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: { Text("注意事项") }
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
