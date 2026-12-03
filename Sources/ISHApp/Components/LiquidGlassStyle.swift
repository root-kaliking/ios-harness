//  ios-harness (ISH)
//  独立 SwiftUI 原生 iOS AI Agent 客户端
//  与 DeepSeek Harness (DSH) / DeepSeek 无任何从属关系，非其移植版本
//  Copyright (c) 2026 ISH Contributors. MIT License.

import SwiftUI

// MARK: - UI 风格环境值

/// 把用户选择的 UI 风格注入视图树，供玻璃组件条件切换。
/// 默认 .classic，保证未注入环境时（如 #Preview）行为可预期。
struct UIStyleEnvironmentKey: EnvironmentKey {
    static let defaultValue: UIStylePreference = .classic
}

extension EnvironmentValues {
    var ishUIStyle: UIStylePreference {
        get { self[UIStyleEnvironmentKey.self] }
        set { self[UIStyleEnvironmentKey.self] = newValue }
    }
}

// MARK: - 液态玻璃核心修饰符

/// 自适应表面：经典模式用系统次级背景；液态玻璃模式在 iOS 26+ 用系统原生
/// .glassEffect()，在 iOS 16～25 用「材质 + 色调 + 高光 + 渐变描边 + 阴影」手写还原。
/// deployment target 保持 iOS 16，原生玻璃通过 #available 安全降级。
private struct AdaptiveGlassSurface: ViewModifier {
    let cornerRadius: CGFloat
    let material: Material
    let tint: Color
    let tintOpacity: Double
    let shadow: Bool

    @Environment(\.ishUIStyle) private var style
    @Environment(\.colorScheme) private var colorScheme

    private var edgeColors: [Color] {
        colorScheme == .dark
            ? [Color.white.opacity(0.38), Color.white.opacity(0.04), Color.black.opacity(0.30)]
            : [Color.white.opacity(0.90), Color.white.opacity(0.10), Color.black.opacity(0.08)]
    }

    private var topSheen: LinearGradient {
        LinearGradient(
            colors: [
                Color.white.opacity(colorScheme == .dark ? 0.16 : 0.42),
                Color.white.opacity(0.0)
            ],
            startPoint: .top,
            endPoint: .center
        )
    }

    private var shadowColor: Color {
        colorScheme == .dark ? Color.black.opacity(0.42) : Color.black.opacity(0.12)
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        switch style {
        case .classic:
            content
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Color(uiColor: .secondarySystemBackground))
                )
        case .liquidGlass:
            if #available(iOS 26, *) {
                // iOS 26+：系统原生 Liquid Glass。glassEffect 必须最后应用；
                // 轻微 tint 保留各卡片的色彩语义，圆角形状与手写版一致。
                content
                    .glassEffect(
                        tintOpacity > 0 ? Glass.regular.tint(tint.opacity(tintOpacity)) : Glass.regular,
                        in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    )
            } else {
                // iOS 16～25：手写材质 + 高光 + 描边 + 阴影 fallback。
                content
                    .background {
                        ZStack {
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .fill(material)
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .fill(tint.opacity(tintOpacity))
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .fill(topSheen)
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .strokeBorder(
                                    LinearGradient(
                                        colors: edgeColors,
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    lineWidth: 1
                                )
                        }
                    }
                    .shadow(
                        color: shadow ? shadowColor : .clear,
                        radius: shadow ? 10 : 0,
                        x: 0,
                        y: shadow ? 4 : 0
                    )
                    .overlay(alignment: .top) {
                        // 顶部一条细高光，模拟玻璃上沿的光线反射。
                        if shadow {
                            Capsule()
                                .fill(LinearGradient(
                                    colors: [Color.clear, Color.white.opacity(colorScheme == .dark ? 0.25 : 0.65), Color.clear],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                ))
                                .frame(height: 1)
                                .padding(.horizontal, cornerRadius * 0.9)
                                .offset(y: 1)
                                .allowsHitTesting(false)
                        }
                    }
            }
        }
    }
}

// MARK: - View 便捷修饰符

extension View {
    /// 通用自适应表面。经典/玻璃由环境中的 uiStyle 决定。
    func ishSurface(
        cornerRadius: CGFloat = 16,
        material: Material = .ultraThinMaterial,
        tint: Color = .accentColor,
        tintOpacity: Double = 0.08,
        shadow: Bool = true
    ) -> some View {
        modifier(
            AdaptiveGlassSurface(
                cornerRadius: cornerRadius,
                material: material,
                tint: tint,
                tintOpacity: tintOpacity,
                shadow: shadow
            )
        )
    }

    /// 列表卡片预设：较大圆角、轻微色调、柔和阴影。
    func ishGlassCard(tint: Color = .accentColor) -> some View {
        ishSurface(cornerRadius: 18, material: .regularMaterial, tint: tint, tintOpacity: 0.06, shadow: true)
    }

    /// 小胶囊/标签预设：无阴影，胶囊形状。
    func ishGlassChip(tint: Color = .accentColor) -> some View {
        ishSurface(cornerRadius: 999, material: .ultraThinMaterial, tint: tint, tintOpacity: 0.12, shadow: false)
    }

    /// 工具栏/导航栏材质。
    /// iOS 26+ 的 TabView 系统自动采用原生 Liquid Glass tabBar，无需干预；
    /// iOS 16～25 则给 tabBar 加半透明材质背景以近似还原。
    @ViewBuilder
    func ishGlassTabBar() -> some View {
        if #available(iOS 26, *) {
            self
        } else if #available(iOS 16.0, *) {
            self.toolbarBackground(.visible, for: .tabBar)
        } else {
            self
        }
    }
}

// MARK: - 玻璃按钮样式

/// 玻璃质感按钮。classic 用系统 bordered 观感，liquidGlass 用材质 + 高光 + 描边。
struct ISHGlassButtonStyle: ButtonStyle {
    var tint: Color = .accentColor
    var prominent: Bool = false

    @Environment(\.ishUIStyle) private var style
    @Environment(\.colorScheme) private var colorScheme

    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        switch style {
        case .classic:
            if prominent {
                configuration.label.buttonStyle(.borderedProminent)
            } else {
                configuration.label.buttonStyle(.bordered)
            }
        case .liquidGlass:
            if #available(iOS 26, *) {
                // iOS 26+：系统原生 Liquid Glass，交互形变与高光由系统处理。
                // 用 glassEffect 直接作用于 label，避免嵌套 buttonStyle 的不确定性。
                configuration.label
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(prominent ? Color.white : Color.primary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .glassEffect(
                        prominent ? Glass.regular.tint(tint) : Glass.regular,
                        in: Capsule()
                    )
                    .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
                    .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
            } else {
                // iOS 16～25：手写材质 + 高光 + 描边按钮。
                configuration.label
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(prominent ? Color.white : Color.primary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background {
                        ZStack {
                            Capsule()
                                .fill(.ultraThinMaterial)
                            Capsule()
                                .fill(tint.opacity(prominent ? 0.55 : 0.14))
                            Capsule()
                                .strokeBorder(
                                    LinearGradient(
                                        colors: [Color.white.opacity(0.7), Color.white.opacity(0.05)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    ),
                                    lineWidth: 1
                                )
                        }
                    }
                    .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.35 : 0.12), radius: 8, x: 0, y: 3)
                    .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
                    .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
            }
        }
    }
}

// MARK: - 玻璃卡片容器（带间距，供多元素组合）

/// 模拟 Liquid Glass 的容器语义：给它内部的玻璃元素提供统一背景与间距。
/// 由于 iOS 16 无原生变形能力，这里用一个柔和的材质底板承载多个玻璃卡片。
struct ISHGlassContainer<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: Content

    @Environment(\.ishUIStyle) private var style

    init(spacing: CGFloat = 16, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    @ViewBuilder
    var body: some View {
        switch style {
        case .classic:
            content
        case .liquidGlass:
            VStack(spacing: spacing) { content }
                .padding(spacing)
                .background(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(.thinMaterial)
                )
        }
    }
}
