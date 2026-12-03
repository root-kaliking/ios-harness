//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI

/// 首次启动的 UI 风格选择页：经典 UI / 液态玻璃 二选一。
/// 两张卡片各自用对应风格实时渲染迷你预览，选择后写入 AppState 并继续。
struct UIStyleChoiceView: View {
    @EnvironmentObject private var appState: AppState
    @State private var selection: UIStylePreference = .liquidGlass

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 24)

            header
                .padding(.horizontal, 28)

            Spacer(minLength: 28)

            VStack(spacing: 18) {
                styleCard(.classic)
                styleCard(.liquidGlass)
            }
            .padding(.horizontal, 24)

            Spacer(minLength: 24)

            continueButton
                .padding(.horizontal, 24)
                .padding(.bottom, 12)

            Text("随时可在「设置 → 界面风格」中更改")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.bottom, 20)
        }
        .background(backgroundGradient)
    }

    // MARK: - 顶部标题

    private var header: some View {
        VStack(spacing: 12) {
            Image(systemName: "sparkles.rectangle.stack")
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .symbolRenderingMode(.hierarchical)

            Text("选择界面风格")
                .font(.system(.title, design: .rounded, weight: .bold))

            Text("这是你第一次打开 ISH。选择喜欢的界面风格，随时可以更改。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    // MARK: - 风格卡片

    private func styleCard(_ style: UIStylePreference) -> some View {
        Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
                selection = style
            }
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                // 迷你预览：强制注入对应风格，让两张卡片展示不同效果。
                MiniPreview(style: style)
                    .frame(height: 132)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                HStack(spacing: 10) {
                    Image(systemName: style.icon)
                        .font(.title3)
                        .foregroundStyle(selection == style ? Color.accentColor : .secondary)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(style.title)
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text(style.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Image(systemName: selection == style ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(selection == style ? Color.accentColor : Color.secondary.opacity(0.5))
                }
                .padding(.horizontal, 4)
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color(uiColor: .secondarySystemBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(
                        selection == style ? Color.accentColor : Color.clear,
                        lineWidth: 2
                    )
            )
            .shadow(
                color: Color.black.opacity(0.08),
                radius: selection == style ? 14 : 6,
                x: 0,
                y: selection == style ? 6 : 2
            )
            .scaleEffect(selection == style ? 1.0 : 0.98)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(style.title)，\(style.subtitle)")
    }

    // MARK: - 继续按钮

    private var continueButton: some View {
        Button {
            appState.uiStyle = selection
        } label: {
            HStack(spacing: 8) {
                Text("继续")
                    .font(.headline)
                Image(systemName: "arrow.right")
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .foregroundStyle(.white)
            .background(
                LinearGradient(
                    colors: [Color.accentColor, Color.accentColor.opacity(0.72)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .clipShape(Capsule())
            .shadow(color: Color.accentColor.opacity(0.35), radius: 12, x: 0, y: 5)
        }
        .buttonStyle(.plain)
    }

    // MARK: - 背景

    private var backgroundGradient: some View {
        LinearGradient(
            colors: [
                Color(uiColor: .systemBackground),
                Color.accentColor.opacity(0.08)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
    }
}

// MARK: - 迷你预览

/// 用指定风格渲染的会话列表缩略图，让用户直观看到两种风格的差异。
private struct MiniPreview: View {
    let style: UIStylePreference

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // 模拟搜索栏
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                Text("搜索会话")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .ishSurface(cornerRadius: 10, shadow: false)
            .environment(\.ishUIStyle, style)

            // 模拟会话行
            ForEach(0..<2, id: \.self) { index in
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.accentColor.opacity(index == 0 ? 0.35 : 0.18))
                        .frame(width: 26, height: 26)
                    VStack(alignment: .leading, spacing: 3) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color.primary.opacity(0.55))
                            .frame(width: index == 0 ? 100 : 78, height: 6)
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color.secondary.opacity(0.35))
                            .frame(width: index == 0 ? 140 : 118, height: 5)
                    }
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .ishGlassCard()
                .environment(\.ishUIStyle, style)
            }
        }
        .padding(10)
        .background(
            LinearGradient(
                colors: [Color.accentColor.opacity(0.18), Color.teal.opacity(0.12)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
    }
}

#Preview {
    UIStyleChoiceView()
        .environmentObject(AppState())
}
