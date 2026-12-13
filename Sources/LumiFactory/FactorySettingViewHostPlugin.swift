import KernelCore
import ProviderSettingView

/// 把 `SettingViewProviding` 的注册归属从「插件」改为「宿主」。
///
/// ## 为什么需要它
///
/// 设置视图管理器插件用 `registerProvider` 替换预注册的默认实现——Provider 因此
/// 归该插件所有，内核 `stop()` 时会连同 Provider 一起撤回。结果是停止内核后
/// `SettingViewProviding` **整个消失**，而不是「条目被撤回」，同一个内核也无法
/// 重启（插件要 `unregisterProvider` 再注册，而 Provider 已经不在注册表里）。
///
/// `registerHostProvider` 注册的 Provider 不归属任何插件，`stop()` 时不会被撤回。
///
/// ## 做法
///
/// 本插件在设置视图管理器之后启动（order 更高），把**当前已注册的同一个实例**
/// 用 `registerHostProvider` 重新登记：不换实现、不换 UI 行为，只改归属。
@MainActor
public final class SettingViewHostPlugin: SuperPlugin {
    public let id = "com.coffic.lumi.plugin.setting-view-host"
    public let order = 4
    public let metadata = PluginMetadata(
        id: "com.coffic.lumi.plugin.setting-view-host",
        name: "Settings Host",
        description: "让设置视图实现在停止内核后依然存在，以便同一个内核可以重启。",
        category: .core,
        policy: .required
    )

    public init() {}

    public func onBoot(kernel: KernelCoreContainer) throws {
        guard let current = kernel.resolveProvider((any SettingViewProviding).self) else {
            return
        }
        kernel.unregisterProvider((any SettingViewProviding).self)
        try kernel.registerHostProvider((any SettingViewProviding).self, current)
    }

    public func onShutdown(kernel: KernelCoreContainer) throws {
        // 宿主级 Provider 由内核在停止后继续持有：重启时设置视图管理器插件会再次替换它。
    }
}
