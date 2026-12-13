#if os(macOS)
import Foundation
import LumiFactoryCore

/// 根 App 入口的唯一接线点。
///
/// `@main`、`@NSApplicationDelegateAdaptor`、`@StateObject` 三个声明必须留在
/// App target（SwiftUI 不接受来自库的入口类型，也不会安装嵌套 App 上的 adaptor），
/// 其余启动顺序由本类型兜住：先关掉窗口状态恢复，再创建启动器，最后把启动器
/// 交给代理——顺序错了就是设置窗在启动时自己冒出来。
///
/// `@NSApplicationDelegateAdaptor` 的实例在根 App `init()` **之后**才创建，
/// 所以启动器先暂存在这里，代理 `init()` 时接管；Swift 也不允许在 `@StateObject`
/// 初始化前读 `self`，宿主无法自己把启动器交给代理。
@MainActor
public enum HostAppEntry {
    /// 代理尚未创建时暂存的启动器（弱引用：根 App 的 `@StateObject` 持有强引用）。
    private static weak var pending: KernelBootstrapper?

    /// 根 App `init()` 里调用，返回值直接包进 `@StateObject`。
    public static func makeBootstrapper(manifest: HostManifest) -> KernelBootstrapper {
        HostAppDelegate.prepareForLaunch()
        let bootstrapper = KernelBootstrapper(manifest: manifest)
        pending = bootstrapper
        HostAppDelegate.current?.bootstrapper = bootstrapper
        return bootstrapper
    }

    /// 代理实例创建时接管暂存的启动器（已有启动器时不动）。
    static func adoptPending(into delegate: HostAppDelegate) {
        guard delegate.bootstrapper == nil, let pending else { return }
        delegate.bootstrapper = pending
    }
}
#endif
