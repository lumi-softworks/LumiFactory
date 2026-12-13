import KernelCore
import ProviderRootView
import ProviderSettingView
import ProviderTheme
import SwiftUI

/// 默认 `ViewFactory` 实现：根视图 + 宿主浮层 + 主题包装。
///
/// 视图组装是纯读取，可在 SwiftUI 视图构建期调用；区域贡献的写入由装配期的
/// 区块桥完成，两者分离是为了避免在 body 求值期间向 `@Published` 字段写入。
@MainActor
public struct DefaultViewFactory: ViewFactory {
    private let wrapMainContent: @MainActor (AnyView, KernelCoreContainer) -> AnyView

    /// - Parameter wrapMainContent: 宿主浮层包装（如插件的全局 overlay）。
    public init(
        wrapMainContent: @escaping @MainActor (AnyView, KernelCoreContainer) -> AnyView = { view, _ in view }
    ) {
        self.wrapMainContent = wrapMainContent
    }

    public func makeMainView(kernel: KernelCoreContainer) throws -> AnyView {
        let content = wrapMainContent(HostMainView.rootContent(kernel: kernel), kernel)
        return themed(content, kernel: kernel)
    }

    public func makeSettingsView(kernel: KernelCoreContainer) throws -> AnyView {
        guard let settings = kernel.resolveProvider((any SettingViewProviding).self) else {
            return AnyView(Text("SettingViewProviding not registered"))
        }
        // 侧边栏顶部 Logo 由设置实现自行渲染，这里不注入。
        return themed(settings.makeSettingView(), kernel: kernel)
    }

    private func themed(_ view: AnyView, kernel: KernelCoreContainer) -> AnyView {
        guard let theme = kernel.resolveProvider((any ProviderTheme.ThemeProviding).self) else {
            return view
        }
        return AnyView(HostThemeView(theme: theme, content: view))
    }
}

/// 共享壳主视图组装。
@MainActor
public enum HostMainView {
    /// 根视图内容（未注册 `RootViewProviding` 时给出可读占位）。
    public static func rootContent(kernel: KernelCoreContainer) -> AnyView {
        guard let rootView = kernel.resolveProvider((any RootViewProviding).self) else {
            return AnyView(Text("RootViewProviding not registered"))
        }
        return AnyView(rootView.makeRootView())
    }

    /// 共享壳用的主视图：**不再套主题包装**。
    ///
    /// 壳层的 `HostThemeView` 已负责明暗外观、窗口背景与 LumiUI 主题桥接，
    /// 再包一层只会造成双重 `preferredColorScheme` 与重复背景。
    public static func shell(
        kernel: KernelCoreContainer,
        wrap: @MainActor (AnyView, KernelCoreContainer) -> AnyView = { view, _ in view }
    ) -> AnyView {
        wrap(rootContent(kernel: kernel), kernel)
    }
}
