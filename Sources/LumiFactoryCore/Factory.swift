import Foundation
import KernelCore
import ProviderRootView
import ProviderSlots
import SwiftUI
import WorkbenchRootView

/// 宿主可声明的物理区块。
///
/// 区块是宿主侧的布局决策：插件只声明语义槽位（`SlotID`），宿主声明
/// 「我要装哪些区块」，`SlotRegionBridge` 负责把槽位贡献落到对应区块。
/// 同一个 `.entry` 槽位在 macOS 落进 `activityBar`，在 iOS 落进 `bottomTabs`——
/// 插件不需要知道平台差异。
public enum FactoryRegion: String, Hashable, Sendable, CaseIterable {
    /// macOS 左侧入口竖栏（承接 `.entry`）。
    case activityBar
    /// iOS 底部标签（承接 `.entry`）。
    case bottomTabs
    /// macOS 窗口工具栏（承接 `.toolbarItem`）。
    case toolbar
    /// iOS 顶部导航栏（承接 `.toolbarItem`）。
    case navigationBar
    /// 侧栏（承接 `.railTab` / `.railSection` / `.railBottomItem`）。
    case rail
    /// 底部状态栏（承接 `.statusItem`）。
    case statusBar
    /// 主内容区（承接 `.content`）。
    case content
    /// 根视图包裹层（承接 `.rootOverlay`）。
    case rootOverlays
    /// 设置入口（承接 `.settingEntry`）。
    case settings
    /// 关于 / 说明书（承接 `.docEntry`）。
    case docs
}

/// 宿主专属区块：把自定义槽位的贡献交给宿主自己渲染。
///
/// App 域区块（聊天分栏、播放器主区等）不适合进共享布局，宿主用本结构
/// 声明「这个槽位的贡献由我处理」，其余仍由共享区块负责。
public struct FactoryCustomRegion: Sendable {
    public let slot: SlotID
    public let install: @MainActor @Sendable (KernelCoreContainer) -> Void
    public let onChange: @MainActor @Sendable (KernelCoreContainer, [SlotContribution]) -> Void

    public init(
        slot: SlotID,
        install: @escaping @MainActor @Sendable (KernelCoreContainer) -> Void = { _ in },
        onChange: @escaping @MainActor @Sendable (KernelCoreContainer, [SlotContribution]) -> Void
    ) {
        self.slot = slot
        self.install = install
        self.onChange = onChange
    }
}

/// 宿主装配的链式入口。
///
/// App 层只描述「我是谁、装哪些区块、挂哪些插件」，装配流水线与区域接线
/// 全部由 `LumiFactory` 解释：
///
/// ```swift
/// let app = Factory.app("Lumi")
///     .identity { $0.accessibilityPrefix = "lumi" }
///     .addActivityBar()
///     .addToolbar()
///     .addRail()
///     .addStatusBar()
///     .plugins { pluginCatalog.makePlugins() }
///     .build()
/// ```
public enum Factory {
    /// 以 App 名开始装配；窗口 id / AX 前缀 / 日志 subsystem 由名字派生，
    /// 宿主可用 `identity { }` 覆盖（已发布的锚点不要随意改）。
    public static func app(_ appName: String) -> FactoryApp {
        let slug = appName.lowercased()
        return FactoryApp(
            identity: HostIdentity(
                appName: appName,
                loggerSubsystem: "com.coffic.\(slug)",
                mainWindowID: "\(slug).main",
                settingsWindowID: "\(slug).settings",
                accessibilityPrefix: slug
            )
        )
    }

    /// 直接从区块开始装配（等价于 `Factory.app("App").addX()`）。
    public static func addActivityBar() -> FactoryApp { app("App").addActivityBar() }
    public static func addBottomTabs() -> FactoryApp { app("App").addBottomTabs() }
    public static func addToolbar() -> FactoryApp { app("App").addToolbar() }
    public static func addNavigationBar() -> FactoryApp { app("App").addNavigationBar() }
    public static func addRail() -> FactoryApp { app("App").addRail() }
    public static func addStatusBar() -> FactoryApp { app("App").addStatusBar() }
    public static func addContent() -> FactoryApp { app("App").addContent() }
    public static func addRootOverlays() -> FactoryApp { app("App").addRootOverlays() }
    public static func addSettings() -> FactoryApp { app("App").addSettings() }
    public static func addDocs() -> FactoryApp { app("App").addDocs() }
}

/// 装配描述：链式声明身份、存储、主题、区块、插件与钩子，最后 `build()` 成 `HostManifest`。
public struct FactoryApp {
    public private(set) var identity: HostIdentity
    public private(set) var storage: HostStorageConfiguration
    public private(set) var theme = HostThemeConfiguration()
    public private(set) var features = HostFeatures()
    public private(set) var legacyPluginIDAliases: [String: String] = [:]
    public private(set) var regions: [FactoryRegion] = []
    public private(set) var customRegions: [FactoryCustomRegion] = []
    public private(set) var workbenchLayout = WorkbenchLayoutConfiguration.standard
    public private(set) var rootViewLayout = RootViewLayoutConfiguration.minimal

    private var makePlugins: @MainActor () -> [any SuperPlugin] = { [] }
    private var pluginFilter: (@MainActor (any SuperPlugin) -> Bool)?
    private var makeRootViewProvider: (@MainActor () -> any RootViewProviding)?
    private var registerProviders: (@MainActor (KernelCoreContainer) throws -> Void)?
    private var wireKernel: (@MainActor (KernelCoreContainer) -> Void)?
    private var makeMainView: (@MainActor (KernelCoreContainer) -> AnyView)?
    private var makeLoadingBrandOverlay: (@MainActor () -> AnyView)?
    private var chatPaneID: String?

    init(identity: HostIdentity) {
        self.identity = identity
        self.storage = HostStorageConfiguration(
            stateStorePluginID: "\(identity.loggerSubsystem).plugin.plugin-manager"
        )
    }

    // MARK: - 身份与配置

    @discardableResult
    public func identity(_ mutate: (inout HostIdentity) -> Void) -> Self {
        var copy = self
        mutate(&copy.identity)
        return copy
    }

    @discardableResult
    public func storage(_ mutate: (inout HostStorageConfiguration) -> Void) -> Self {
        var copy = self
        mutate(&copy.storage)
        return copy
    }

    @discardableResult
    public func theme(_ mutate: (inout HostThemeConfiguration) -> Void) -> Self {
        var copy = self
        mutate(&copy.theme)
        return copy
    }

    @discardableResult
    public func features(_ mutate: (inout HostFeatures) -> Void) -> Self {
        var copy = self
        mutate(&copy.features)
        return copy
    }

    /// macOS 状态栏入口配置（MenuBarHostKit 参数 + 弹窗菜单行）。
    @discardableResult
    public func statusBar(_ configuration: HostStatusBarConfiguration) -> Self {
        var copy = self
        copy.features.statusBar = configuration
        return copy
    }

    @discardableResult
    public func legacyPluginIDAliases(_ aliases: [String: String]) -> Self {
        var copy = self
        copy.legacyPluginIDAliases = aliases
        return copy
    }

    // MARK: - 区块

    @discardableResult
    public func add(_ region: FactoryRegion) -> Self {
        var copy = self
        guard !copy.regions.contains(region) else { return copy }
        copy.regions.append(region)
        return copy
    }

    @discardableResult public func addActivityBar() -> Self { add(.activityBar) }
    @discardableResult public func addBottomTabs() -> Self { add(.bottomTabs) }
    @discardableResult public func addToolbar() -> Self { add(.toolbar) }
    @discardableResult public func addNavigationBar() -> Self { add(.navigationBar) }
    @discardableResult public func addRail() -> Self { add(.rail) }
    @discardableResult public func addStatusBar() -> Self { add(.statusBar) }
    @discardableResult public func addContent() -> Self { add(.content) }
    @discardableResult public func addRootOverlays() -> Self { add(.rootOverlays) }
    @discardableResult public func addSettings() -> Self { add(.settings) }
    @discardableResult public func addDocs() -> Self { add(.docs) }

    /// 声明聊天分栏：把 `ChatSectionProviding` 挂成根视图的尾部面板。
    ///
    /// 聊天分栏是 App 域区域（不在共享槽位里），显隐与宽度跟随聊天区 Provider。
    @discardableResult
    public func addChatPane(id: String) -> Self {
        var copy = self
        copy.chatPaneID = id
        return copy
    }

    /// 声明一个宿主专属区块：`slot` 的贡献由 `onChange` 交给宿主渲染。
    @discardableResult
    public func addCustomRegion(
        _ slot: SlotID,
        install: @escaping @MainActor @Sendable (KernelCoreContainer) -> Void = { _ in },
        onChange: @escaping @MainActor @Sendable (KernelCoreContainer, [SlotContribution]) -> Void
    ) -> Self {
        var copy = self
        copy.customRegions.append(
            FactoryCustomRegion(slot: slot, install: install, onChange: onChange)
        )
        return copy
    }

    /// 工作台根视图的布局配置（声明了 `activityBar` / `rail` 时生效）。
    @discardableResult
    public func workbenchLayout(_ configuration: WorkbenchLayoutConfiguration) -> Self {
        var copy = self
        copy.workbenchLayout = configuration
        return copy
    }

    /// 通用根视图的布局配置（未声明 `activityBar` / `rail` 时生效）。
    @discardableResult
    public func rootViewLayout(_ configuration: RootViewLayoutConfiguration) -> Self {
        var copy = self
        copy.rootViewLayout = configuration
        return copy
    }

    /// 完全自定义根视图（逃生舱：共享区块无法表达布局时使用）。
    @discardableResult
    public func rootViewProvider(
        _ make: @escaping @MainActor () -> any RootViewProviding
    ) -> Self {
        var copy = self
        copy.makeRootViewProvider = make
        return copy
    }

    // MARK: - 插件与钩子

    @discardableResult
    public func plugins(_ make: @escaping @MainActor () -> [any SuperPlugin]) -> Self {
        var copy = self
        copy.makePlugins = make
        return copy
    }

    @discardableResult
    public func pluginFilter(
        _ filter: @escaping @MainActor (any SuperPlugin) -> Bool
    ) -> Self {
        var copy = self
        copy.pluginFilter = filter
        return copy
    }

    /// App 域 Provider 注册钩子（插件 boot 之前执行）。
    @discardableResult
    public func onRegisterProviders(
        _ hook: @escaping @MainActor (KernelCoreContainer) throws -> Void
    ) -> Self {
        var copy = self
        copy.registerProviders = hook
        return copy
    }

    /// App 域接线钩子（共享区块接线之后执行）。
    @discardableResult
    public func onWire(_ hook: @escaping @MainActor (KernelCoreContainer) -> Void) -> Self {
        var copy = self
        copy.wireKernel = hook
        return copy
    }

    @discardableResult
    public func mainView(
        _ make: @escaping @MainActor (KernelCoreContainer) -> AnyView
    ) -> Self {
        var copy = self
        copy.makeMainView = make
        return copy
    }

    @discardableResult
    public func loadingBrandOverlay(
        _ make: @escaping @MainActor () -> AnyView
    ) -> Self {
        var copy = self
        copy.makeLoadingBrandOverlay = make
        return copy
    }

    // MARK: - 装配

    /// 产出宿主清单。
    ///
    /// 区块接线由本包接管：声明了哪些区块，装配期就装哪些区域 Provider 与
    /// 根视图区域，共享的根视图接线因此必须关闭（`skipsSharedRootViewWiring`）。
    public func build() -> HostManifest {
        let regions = self.regions
        let customRegions = self.customRegions
        let usesWorkbench = regions.contains(.activityBar) || regions.contains(.rail)
        let workbenchLayout = self.workbenchLayout
        let rootViewLayout = self.rootViewLayout
        let rootProviderOverride = makeRootViewProvider
        let registerHook = registerProviders
        let wireHook = wireKernel
        let chatPaneID = self.chatPaneID

        var features = self.features
        features.skipsSharedRootViewWiring = true

        let contentAccessibilityIdentifier = features.appliesWindowContentIdentifiers
            ? "\(identity.accessibilityPrefix).main.window"
            : nil

        return HostManifest(
            identity: identity,
            makePlugins: makePlugins,
            pluginFilter: pluginFilter,
            storage: storage,
            theme: theme,
            legacyPluginIDAliases: legacyPluginIDAliases,
            rootViewLayout: rootViewLayout,
            makeRootViewProvider: rootProviderOverride ?? {
                usesWorkbench
                    ? WorkbenchRootViewProviding(layout: workbenchLayout)
                    : FactoryRootViewProviding(layout: rootViewLayout)
            },
            registerProviders: { kernel in
                try FactoryRegionProviders.register(regions: regions, kernel: kernel)
                try registerHook?(kernel)
            },
            wireKernel: { kernel in
                SlotRegionBridge(
                    kernel: kernel,
                    regions: regions,
                    customRegions: customRegions,
                    contentAccessibilityIdentifier: contentAccessibilityIdentifier
                ).start()
                if let chatPaneID {
                    HostChatPaneWiring.wire(kernel: kernel, id: chatPaneID)
                }
                wireHook?(kernel)
            },
            makeMainView: makeMainView,
            makeLoadingBrandOverlay: makeLoadingBrandOverlay,
            features: features
        )
    }
}
