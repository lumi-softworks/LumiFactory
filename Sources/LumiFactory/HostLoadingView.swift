import LumiUI
import SwiftUI

/// 内核启动加载视图（品牌无关的通用版）。
///
/// 两处关键设计（来自 Cisum 的教训）：
///
/// **背景必须与主界面同源。** 加载页直接复用主界面的全局背景
/// （`chromeTheme.makeGlobalBackground`），两者必然一致，不会出现
/// 「加载页暗 → 主界面亮」的明暗闪烁。
///
/// **内容延迟露出。** 内核启动通常只需百毫秒量级，此时展示任何加载页
/// 都只是让用户看到一次闪烁。品牌标记与文案延迟 400ms 才出现：启动够快，
/// 这一屏根本不会出现；启动确实慢，它才作为「有内容的等待」发挥作用。
/// 背景始终立即绘制，保证窗口不会是一片空白。
///
/// **文字颜色不依赖已注册主题。** 主题插件恰好在这块加载页展示期间才完成
/// 注册；注册前 `LumiDefaultTheme` 的 adaptive 颜色会走暗色分支，在浅色
/// 窗口上渲染成白底白字。这里在主题就绪前使用自带的启动配色（跟随系统
/// 明暗），就绪后再切回主题色。
public struct HostLoadingView: View {
    private static let contentRevealDelay = Duration.milliseconds(400)

    private let appName: String
    private let accessibilityPrefix: String
    private let brandOverlay: AnyView?

    @ObservedObject private var themeRegistry = LumiUIThemeRegistry.shared
    @LumiTheme private var theme
    @Environment(\.colorScheme) private var colorScheme

    private enum Stage: Int, CaseIterable {
        case starting
        case loadingPlugins
        case preparingInterface

        var message: String {
            switch self {
            case .starting: String(localized: "Starting…", bundle: .module)
            case .loadingPlugins: String(localized: "Loading plugins…", bundle: .module)
            case .preparingInterface: String(localized: "Preparing the interface…", bundle: .module)
            }
        }
    }

    @State private var stage: Stage = .starting
    @State private var revealsContent = false
    @State private var stageTask: Task<Void, Never>?
    @State private var revealTask: Task<Void, Never>?

    public init(appName: String, accessibilityPrefix: String, brandOverlay: AnyView? = nil) {
        self.appName = appName
        self.accessibilityPrefix = accessibilityPrefix
        self.brandOverlay = brandOverlay
    }

    public var body: some View {
        GeometryReader { geometry in
            ZStack {
                // 兜底底色：主题尚未注册时全局背景是全透明的，
                // 没有这一层窗口会是一片空白。
                startupBackdrop
                    .ignoresSafeArea()

                themeRegistry.chromeTheme.makeGlobalBackground(proxy: geometry)
                    .ignoresSafeArea()

                ambientGlow
                    .ignoresSafeArea()
                    // 主题自带的全局背景已带辉光，注册完成后淡出这一层避免叠加过重。
                    .opacity(usesRegisteredTheme ? 0 : 1)
                    .animation(.easeOut(duration: 0.4), value: usesRegisteredTheme)

                if revealsContent {
                    content
                        .transition(.opacity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(accessibilityPrefix).kernel.loading")
        .onAppear { startSequence() }
        .onDisappear {
            stageTask?.cancel()
            revealTask?.cancel()
        }
    }

    /// 跟随系统的中性窗口底色：起点不与终点（浅色或深色主题）相斥。
    private var startupBackdrop: Color {
        #if canImport(AppKit)
        Color(nsColor: .windowBackgroundColor)
        #elseif canImport(UIKit)
        Color(uiColor: .systemBackground)
        #else
        theme.background
        #endif
    }

    /// 主题注册完成前也能看到一层很淡的品牌辉光，避免窗口退化成纯色背景。
    /// 注册后主题自带的全局背景叠加在同一位置，这一层保持低透明度不会打架。
    private var ambientGlow: some View {
        RadialGradient(
            colors: [
                loadingAccent.opacity(colorScheme == .dark ? 0.18 : 0.07),
                loadingAccent.opacity(0.02),
                .clear,
            ],
            center: .center,
            startRadius: 0,
            endRadius: 460
        )
    }

    private var content: some View {
        HostLoadingContent(
            appName: appName,
            message: stage.message,
            brandOverlay: brandOverlay
        )
    }

    private var usesRegisteredTheme: Bool {
        themeRegistry.catalog != nil
    }

    private var loadingPalette: HostLoadingPalette {
        HostLoadingPalette(scheme: colorScheme)
    }

    private var loadingAccent: Color {
        usesRegisteredTheme ? theme.primary : loadingPalette.accent
    }

    private func startSequence() {
        revealTask = Task { @MainActor in
            try? await Task.sleep(for: Self.contentRevealDelay)
            guard !Task.isCancelled else { return }
            revealsContent = true
        }

        stageTask = Task { @MainActor in
            let schedule: [(Stage, Duration)] = [
                (.loadingPlugins, .milliseconds(260)),
                (.preparingInterface, .milliseconds(520))
            ]
            for (next, delay) in schedule {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
                stage = next
            }
        }
    }
}

/// 加载页可见内容：品牌标记 + 应用名 + 阶段文案。
///
/// 与背景/时序解耦，可被单测用 `ImageRenderer` 直接渲染。
struct HostLoadingContent: View {
    let appName: String
    let message: String
    let brandOverlay: AnyView?

    @ObservedObject private var themeRegistry = LumiUIThemeRegistry.shared
    @LumiTheme private var theme
    @LumiMotionPreferenceReader private var motionPreference
    @Environment(\.colorScheme) private var colorScheme

    private var palette: HostLoadingPalette {
        HostLoadingPalette(scheme: colorScheme)
    }

    private var usesRegisteredTheme: Bool {
        themeRegistry.catalog != nil
    }

    private var titleColor: Color {
        usesRegisteredTheme ? theme.textPrimary : palette.title
    }

    private var messageColor: Color {
        usesRegisteredTheme ? theme.textSecondary : palette.message
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)

            VStack(spacing: AppUI.Spacing.xl) {
                HostLoadingBrandView(overlay: brandOverlay)
                labels
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, AppUI.Spacing.xl)
    }

    private var labels: some View {
        VStack(spacing: AppUI.Spacing.sm) {
            Text(appName)
                .font(.system(size: 24, weight: .semibold, design: .rounded))
                .tracking(0.4)
                .foregroundStyle(titleColor)

            Text(message)
                .font(AppUI.Typography.body)
                .foregroundStyle(messageColor)
                .contentTransition(.opacity)
                .animation(
                    motionPreference.allowsMotion ? .easeInOut(duration: 0.25) : nil,
                    value: message
                )
        }
    }
}

/// 主题注册前的启动配色，按系统明暗解析。
///
/// 取值与默认主题「森林墨」的明暗两套色板一致，所以主题注册完成时的切换
/// 不会出现色相跳变；同时保证浅色下是深色文字、深色下是浅色文字，
/// 不会重现「白底白字」。
struct HostLoadingPalette {
    let scheme: ColorScheme

    var accentHex: String { scheme == .dark ? "34D399" : "059669" }
    var secondaryAccentHex: String { scheme == .dark ? "F59E0B" : "D97706" }
    var titleHex: String { scheme == .dark ? "FAFAF9" : "1C1917" }
    var messageHex: String { scheme == .dark ? "D6D3D1" : "57534E" }
    /// 仅用于对比度回归测试的参考底色（系统窗口背景的近似值）。
    var backdropHex: String { scheme == .dark ? "1C1C1A" : "FFFFFF" }

    var accent: Color { Color(hex: accentHex) }
    var secondaryAccent: Color { Color(hex: secondaryAccentHex) }
    var title: Color { Color(hex: titleHex) }
    var message: Color { Color(hex: messageHex) }
}

/// 加载页品牌区：呼吸辉光 + 旋转进度环 + 可选的宿主品牌标记叠加层。
///
/// 无时序状态，可独立渲染（单测用 ImageRenderer 验证叠加层契约）。
struct HostLoadingBrandView: View {
    var overlay: AnyView?

    @ObservedObject private var themeRegistry = LumiUIThemeRegistry.shared
    @LumiTheme private var theme
    @Environment(\.colorScheme) private var colorScheme
    @LumiMotionPreferenceReader private var motionPreference

    @State private var isBreathing = false

    private var palette: HostLoadingPalette {
        HostLoadingPalette(scheme: colorScheme)
    }

    private var usesRegisteredTheme: Bool {
        themeRegistry.catalog != nil
    }

    private var accent: Color {
        usesRegisteredTheme ? theme.primary : palette.accent
    }

    private var secondaryAccent: Color {
        usesRegisteredTheme ? theme.primarySecondary : palette.secondaryAccent
    }

    var body: some View {
        ZStack {
            halo
            trackRing
            progressRing

            if let overlay {
                overlay
            }
        }
        .frame(width: 200, height: 200)
        .onAppear {
            isBreathing = motionPreference.allowsMotion
        }
        .onChange(of: motionPreference.allowsMotion) { _, allowsMotion in
            isBreathing = allowsMotion
        }
    }

    /// 环内柔光：缓慢呼吸，给「等待」一个可感知的生命感。
    private var halo: some View {
        Circle()
            .fill(
                RadialGradient(
                    colors: [
                        accent.opacity(colorScheme == .dark ? 0.30 : 0.18),
                        accent.opacity(0.05),
                        .clear,
                    ],
                    center: .center,
                    startRadius: 8,
                    endRadius: 100
                )
            )
            .frame(width: 190, height: 190)
            .blur(radius: 10)
            .scaleEffect(isBreathing ? 1.05 : 0.95)
            .opacity(isBreathing ? 1 : 0.85)
            .animation(
                isBreathing ? .easeInOut(duration: 2.4).repeatForever(autoreverses: true) : nil,
                value: isBreathing
            )
    }

    /// 完整底环：给出「这是一圈进度」的参照，即使动画停在中间也能看懂。
    private var trackRing: some View {
        Circle()
            .strokeBorder(accent.opacity(0.10), lineWidth: 3)
            .frame(width: 168, height: 168)
    }

    /// 沿底环旋转的渐变光弧：尾部透明、头部实色，像一颗绕行的流星。
    private var progressRing: some View {
        TimelineView(.animation(paused: !motionPreference.allowsMotion)) { context in
            let angle = context.date.timeIntervalSinceReferenceDate
                .truncatingRemainder(dividingBy: 1.4) / 1.4 * 360

            Circle()
                .trim(from: 0, to: 0.62)
                .stroke(
                    AngularGradient(
                        stops: [
                            .init(color: accent.opacity(0), location: 0),
                            .init(color: accent.opacity(0.45), location: 0.12),
                            .init(color: accent, location: 0.40),
                            .init(color: secondaryAccent, location: 0.58),
                            .init(color: secondaryAccent, location: 0.62),
                        ],
                        center: .center
                    ),
                    style: StrokeStyle(lineWidth: 4, lineCap: .round)
                )
                .frame(width: 168, height: 168)
                .rotationEffect(.degrees(motionPreference.allowsMotion ? angle : 0))
                .opacity(motionPreference.allowsMotion ? 1 : 0.55)
        }
    }
}
