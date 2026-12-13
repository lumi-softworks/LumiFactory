// swift-tools-version: 6.0
// LumiFactory: 兄弟 App 共享的宿主装配引擎与窗口壳（Composition Root as a Package）。
//
// 设计原则：
// - 功能是数据，应用是解释器：App 只提供 HostManifest（插件清单 + 品牌配置 + 钩子），
//   装配流水线、窗口壳、启动失败归因全部由本包解释执行。
// - 只依赖契约与基础设施（KernelCore / Provider* / KitLLM / LumiUI / LumiThemePack /
//   LumiSettings，以及根视图基础设施 WorkbenchRootView 的 ConfigurableRootViewProviding），
//   不依赖任何业务插件包——插件由宿主经 manifest.makePlugins 注入。
//
// target 划分：
// - LumiFactoryCore：跨平台装配流水线与共享视图（清单 / 内核装配 / 启动器 /
//   根窗口内容 / 加载页 / 失败页 / 槽位桥），也是唯一携带资源（文案）的 target；
// - LumiFactoryDesktop：macOS 壳（AppDelegate / 入口 / 场景 / 命令 / 设置窗口 / 状态栏）；
// - LumiFactoryMobile：iOS / visionOS 壳（Tab 壳）；
// - LumiFactory：兼容门面，`@_exported` 转出上述三者，既有宿主 `import LumiFactory`
//   不必改源码；只面向单一平台的宿主应直接依赖 Core + 对应平台 target。
import PackageDescription

let package = Package(
    name: "LumiFactory",
    platforms: [.macOS(.v14), .iOS(.v17), .visionOS(.v1)],
    products: [
        .library(name: "LumiFactory", targets: ["LumiFactory"]),
        .library(name: "LumiFactoryCore", targets: ["LumiFactoryCore"]),
        .library(name: "LumiFactoryDesktop", targets: ["LumiFactoryDesktop"]),
        .library(name: "LumiFactoryMobile", targets: ["LumiFactoryMobile"]),
    ],
    dependencies: [
        .package(url: "https://github.com/lumi-softworks/LumiKernel.git", from: "1.1.0"),
        // ProviderSlots 语义槽位契约（1.29.0 起）由本包的 SlotRegionBridge 消费。
        .package(url: "https://github.com/lumi-softworks/LumiProviders.git", from: "1.29.0"),
        .package(url: "https://github.com/lumi-softworks/LumiUI.git", from: "1.13.1"),
        .package(url: "https://github.com/lumi-softworks/LumiThemePack.git", from: "1.0.12"),
        .package(url: "https://github.com/lumi-softworks/LumiSettings.git", from: "1.1.2"),
        // 1.3.0 起模块改名 WorkbenchRootView（核心 API 不变）；JuiceNote 等
        // Workbench 宿主需要 1.3.x 的 Overlay 宿主与重复注入去重修复。
        .package(url: "https://github.com/lumi-softworks/LumiPluginRootView.git", from: "1.3.2"),
        // App 域 Provider 栈（会话 / 消息 / AgentLoop / 工具 / LLM）的契约包：
        // 由 `DefaultProviderFactory` 统一装配，宿主不再自己拼这批 Provider。
        .package(url: "https://github.com/lumi-softworks/LumiKitLLM.git", from: "1.4.0"),
        .package(url: "https://github.com/lumi-softworks/LumiProviderAgentLoop.git", from: "1.0.1"),
        .package(url: "https://github.com/lumi-softworks/LumiProviderConversationInputBlock.git", from: "1.0.0"),
        .package(url: "https://github.com/lumi-softworks/LumiProviderLifecycleHooks.git", from: "1.0.0"),
        .package(url: "https://github.com/lumi-softworks/LumiProviderLLMContext.git", from: "1.1.0"),
        .package(url: "https://github.com/lumi-softworks/LumiProviderLLMManager.git", from: "1.0.0"),
        .package(url: "https://github.com/lumi-softworks/LumiProviderMessage.git", from: "1.0.3"),
        .package(url: "https://github.com/lumi-softworks/LumiProviderMessageRendering.git", from: "1.0.0"),
        .package(url: "https://github.com/lumi-softworks/LumiProviderMessageSender.git", from: "1.0.1"),
        .package(url: "https://github.com/lumi-softworks/LumiProviderMessageStreaming.git", from: "1.1.0"),
        .package(url: "https://github.com/lumi-softworks/LumiProviderToolManager.git", from: "1.0.5"),
    ],
    targets: [
        .target(
            name: "LumiFactoryCore",
            dependencies: [
                .product(name: "KernelCore", package: "LumiKernel"),
                .product(name: "LumiUI", package: "LumiUI"),
                .product(name: "LumiThemePack", package: "LumiThemePack"),
                .product(name: "ProviderSettingView", package: "LumiSettings"),
                .product(name: "ProviderActivityBar", package: "LumiProviders"),
                .product(name: "ProviderCommand", package: "LumiProviders"),
                .product(name: "ProviderContentView", package: "LumiProviders"),
                .product(name: "ProviderDiskCache", package: "LumiProviders"),
                .product(name: "ProviderDocsView", package: "LumiProviders"),
                .product(name: "ProviderLogo", package: "LumiProviders"),
                .product(name: "ProviderMenuBar", package: "LumiProviders"),
                .product(name: "ProviderPluginControl", package: "LumiProviders"),
                .product(name: "ProviderPluginManaging", package: "LumiProviders"),
                .product(name: "ProviderRailView", package: "LumiProviders"),
                .product(name: "ProviderRootView", package: "LumiProviders"),
                .product(name: "ProviderSlots", package: "LumiProviders"),
                .product(name: "ProviderStatusBar", package: "LumiProviders"),
                .product(name: "ProviderMobileTabBar", package: "LumiProviders"),
                .product(name: "ProviderStorage", package: "LumiProviders"),
                .product(name: "ProviderTheme", package: "LumiProviders"),
                .product(name: "ProviderToast", package: "LumiProviders"),
                .product(name: "ProviderToolbar", package: "LumiProviders"),
                .product(name: "ProviderAgentRules", package: "LumiProviders"),
                .product(name: "ProviderChatSection", package: "LumiProviders"),
                .product(name: "ProviderConversation", package: "LumiProviders"),
                .product(name: "ProviderConversationInput", package: "LumiProviders"),
                .product(name: "ProviderDeveloperMode", package: "LumiProviders"),
                .product(name: "ProviderIdleTime", package: "LumiProviders"),
                .product(name: "ProviderNetwork", package: "LumiProviders"),
                .product(name: "ProviderProject", package: "LumiProviders"),
                .product(name: "ProviderPromptSuggestion", package: "LumiProviders"),
                .product(name: "ProviderSkill", package: "LumiProviders"),
                .product(name: "WorkbenchRootView", package: "LumiPluginRootView"),
                .product(name: "KitLLM", package: "LumiKitLLM"),
                .product(name: "ProviderAgentLoop", package: "LumiProviderAgentLoop"),
                .product(name: "ProviderConversationInputBlock", package: "LumiProviderConversationInputBlock"),
                .product(name: "ProviderLifecycleHooks", package: "LumiProviderLifecycleHooks"),
                .product(name: "ProviderLLMContext", package: "LumiProviderLLMContext"),
                .product(name: "ProviderLLMManager", package: "LumiProviderLLMManager"),
                .product(name: "ProviderMessage", package: "LumiProviderMessage"),
                .product(name: "ProviderMessageRendering", package: "LumiProviderMessageRendering"),
                .product(name: "ProviderMessageSender", package: "LumiProviderMessageSender"),
                .product(name: "ProviderMessageStreaming", package: "LumiProviderMessageStreaming"),
                .product(name: "ProviderToolManager", package: "LumiProviderToolManager"),
            ],
            resources: [
                .process("Resources")
            ]
        ),
        .target(
            name: "LumiFactoryDesktop",
            dependencies: [
                "LumiFactoryCore",
                .product(name: "KernelCore", package: "LumiKernel"),
                .product(name: "LumiUI", package: "LumiUI"),
                .product(name: "ProviderSettingView", package: "LumiSettings"),
                .product(name: "ProviderCommand", package: "LumiProviders"),
                .product(name: "ProviderLogo", package: "LumiProviders"),
                .product(name: "ProviderMenuBar", package: "LumiProviders"),
                .product(name: "MenuBarHostKit", package: "LumiProviders"),
                .product(name: "ProviderStorage", package: "LumiProviders"),
                .product(name: "ProviderTheme", package: "LumiProviders"),
                .product(name: "ProviderToast", package: "LumiProviders"),
            ]
        ),
        .target(
            name: "LumiFactoryMobile",
            dependencies: [
                "LumiFactoryCore",
                .product(name: "KernelCore", package: "LumiKernel"),
                .product(name: "ProviderSettingView", package: "LumiSettings"),
            ]
        ),
        .target(
            name: "LumiFactory",
            dependencies: [
                "LumiFactoryCore",
                "LumiFactoryDesktop",
                "LumiFactoryMobile",
            ]
        ),
        .testTarget(
            name: "LumiFactoryTests",
            dependencies: [
                "LumiFactoryCore",
                "LumiFactoryDesktop",
                .product(name: "KernelCore", package: "LumiKernel"),
                .product(name: "ProviderStorage", package: "LumiProviders"),
                .product(name: "ProviderRootView", package: "LumiProviders"),
                .product(name: "ProviderTheme", package: "LumiProviders"),
                .product(name: "ProviderToast", package: "LumiProviders"),
                .product(name: "ProviderPluginManaging", package: "LumiProviders"),
                .product(name: "ProviderLogo", package: "LumiProviders"),
                .product(name: "ProviderSettingView", package: "LumiSettings"),
                .product(name: "WorkbenchRootView", package: "LumiPluginRootView"),
            ]
        ),
    ]
)
