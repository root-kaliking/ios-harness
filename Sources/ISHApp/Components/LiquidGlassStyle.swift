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
/// .glassEffect()，在 iOS 16～25 用多层手写还原（材质 + 斜向镜面光带 +
/// 边缘聚光 + 双层描边厚度 + 内外阴影）。deployment target 保持 iOS 16。
private struct AdaptiveGlassSurface: ViewModifier {
    let cornerRadius: CGFloat
    let material: Material
    let tint: Color
    let tintOpacity: Double
    let shadow: Bool

    @Environment(\.ishUIStyle) private var style
    @Environment(\.colorScheme) private var colorScheme

    /// 边缘聚光：真实玻璃的边缘会聚集光线，上缘最亮、下缘带一点暗边。
    private var edgeGradient: LinearGradient {
        colorScheme == .dark
            ? LinearGradient(
                colors: [Color.white.opacity(0.42), Color.white.opacity(0.08), Color.white.opacity(0.02), Color.black.opacity(0.38)],
                startPoint: .top, endPoint: .bottom)
            : LinearGradient(
                colors: [Color.white.opacity(0.95), Color.white.opacity(0.28), Color.white.opacity(0.06), Color.black.opacity(0.12)],
                startPoint: .top, endPoint: .bottom)
    }

    /// 斜向镜面光带：Liquid Glass 最标志性的反射——一条从左上扫向右下的柔和亮带。
    private var specularGradient: LinearGradient {
        let peak = colorScheme == .dark ? 0.13 : 0.34
        return LinearGradient(
            colors: [
                Color.white.opacity(0.0),
                Color.white.opacity(peak * 0.35),
                Color.white.opacity(peak),
                Color.white.opacity(peak * 0.25),
                Color.white.opacity(0.0)
            ],
            startPoint: UnitPoint(x: -0.2, y: 0),
            endPoint: UnitPoint(x: 1.1, y: 1)
        )
    }

    /// 顶部弧形高光：模拟光线在玻璃上沿的聚集。
    private var topSheen: LinearGradient {
        LinearGradient(
            colors: [
                Color.white.opacity(colorScheme == .dark ? 0.20 : 0.50),
                Color.white.opacity(colorScheme == .dark ? 0.04 : 0.12),
                Color.white.opacity(0.0)
            ],
            startPoint: .top,
            endPoint: .center
        )
    }

    private var shadowColor: Color {
        colorScheme == .dark ? Color.black.opacity(0.45) : Color.black.opacity(0.14)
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
                // iOS 26+：系统原生 Liquid Glass。glassEffect 必须最后应用。
                content
                    .glassEffect(
                        tintOpacity > 0 ? Glass.regular.tint(tint.opacity(tintOpacity)) : Glass.regular,
                        in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    )
            } else {
                // iOS 16～25：多层手写还原，追求"液态"观感。
                content
                    .background {
                        ZStack {
                            // 1. 通透材质基底——让背景透出来才有玻璃感。
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .fill(material)
                            // 2. 彩色玻璃色调——比原来更明显，赋予玻璃颜色。
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .fill(tint.opacity(tintOpacity))
                            // 3. 斜向镜面光带——液态感的核心。
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .fill(specularGradient)
                            // 4. 顶部弧形高光。
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .fill(topSheen)
                            // 5. 边缘聚光描边（上亮下暗）。
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .strokeBorder(edgeGradient, lineWidth: 1.15)
                            // 6. 内侧极细亮线——制造玻璃厚度。
                            RoundedRectangle(cornerRadius: max(cornerRadius - 2, 0), style: .continuous)
                                .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.10 : 0.35), lineWidth: 0.5)
                        }
                    }
                    .shadow(color: shadow ? shadowColor : .clear, radius: shadow ? 14 : 0, x: 0, y: shadow ? 6 : 0)
                    .overlay(alignment: .top) {
                        // 顶部一条细高光，模拟玻璃上沿的镜面反射。
                        if shadow {
                            Capsule()
                                .fill(LinearGradient(
                                    colors: [Color.clear, Color.white.opacity(colorScheme == .dark ? 0.30 : 0.80), Color.clear],
                                    startPoint: .leading, endPoint: .trailing))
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
        cornerRadius: CGFloat = 18,
        material: Material = .ultraThinMaterial,
        tint: Color = .accentColor,
        tintOpacity: Double = 0.12,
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
        ishSurface(cornerRadius: 20, material: .thinMaterial, tint: tint, tintOpacity: 0.10, shadow: true)
    }

    /// 小胶囊/标签预设：无阴影，胶囊形状。
    func ishGlassChip(tint: Color = .accentColor) -> some View {
        ishSurface(cornerRadius: 999, material: .ultraThinMaterial, tint: tint, tintOpacity: 0.16, shadow: false)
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

/// 玻璃质感按钮。classic 用系统 bordered 观感，liquidGlass 用材质 + 镜面光带 + 描边。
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
                configuration.label
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(prominent ? Color.white : Color.primary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background {
                        ZStack {
                            Capsule().fill(.ultraThinMaterial)
                            Capsule().fill(tint.opacity(prominent ? 0.58 : 0.16))
                            // 斜向镜面光带
                            Capsule().fill(LinearGradient(
                                colors: [Color.white.opacity(0.0), Color.white.opacity(colorScheme == .dark ? 0.12 : 0.38), Color.white.opacity(0.0)],
                                startPoint: UnitPoint(x: -0.1, y: 0), endPoint: UnitPoint(x: 1, y: 1)))
                            Capsule().strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(colorScheme == .dark ? 0.5 : 0.9), Color.white.opacity(0.05), Color.black.opacity(0.1)],
                                    startPoint: .top, endPoint: .bottom),
                                lineWidth: 1.1)
                        }
                    }
                    .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.4 : 0.16), radius: 9, x: 0, y: 4)
                    .scaleEffect(configuration.isPressed ? 0.95 : 1.0)
                    .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
            }
        }
    }
}

// MARK: - 玻璃卡片容器（带间距，供多元素组合）

/// 模拟 Liquid Glass 的容器语义：给它内部的玻璃元素提供统一背景与间距。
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
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .fill(.thinMaterial)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.25), lineWidth: 0.6)
                )
        }
    }
}

// MARK: - 液态玻璃氛围背景

/// 一束模糊的彩色光晕。玻璃材质折射这些色块时会产生真实液态玻璃的通透彩色感，
/// 这是"一眼可辨"的关键：经典模式是纯系统背景，液态模式有流动的光晕底板。
private struct GlassAmbientBlob: View {
    let color: Color
    let size: CGFloat
    let x: CGFloat
    let y: CGFloat

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .blur(radius: size * 0.42)
            .offset(x: x, y: y)
    }
}

/// 液态玻璃页面氛围背景：系统底色 + 两团彩色光晕。
/// 只在 liquidGlass 模式显示；经典模式返回系统背景色。
struct LiquidGlassAmbientBackground: View {
    @Environment(\.ishUIStyle) private var style
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground)
            if style == .liquidGlass {
                GlassAmbientBlob(
                    color: Color.accentColor.opacity(colorScheme == .dark ? 0.22 : 0.20),
                    size: 320, x: -110, y: -220
                )
                GlassAmbientBlob(
                    color: Color.teal.opacity(colorScheme == .dark ? 0.16 : 0.14),
                    size: 280, x: 150, y: 260
                )
            }
        }
    }
}

extension View {
    /// 给页面垫一层液态玻璃氛围背景（配合 List 的 .scrollContentBackground(.hidden) 使用）。
    func ishAmbientBackground() -> some View {
        self.background(LiquidGlassAmbientBackground().ignoresSafeArea())
    }
}
