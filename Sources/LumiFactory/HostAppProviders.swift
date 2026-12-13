import Foundation
import KernelCore
import KitLLM
import OSLog
import ProviderActivityBar
import ProviderAgentLoop
import ProviderAgentRules
import ProviderChatSection
import ProviderCommand
import ProviderContentView
import ProviderConversation
import ProviderConversationInput
import ProviderConversationInputBlock
import ProviderDeveloperMode
import ProviderDiskCache
import ProviderDocsView
import ProviderIdleTime
import ProviderLLMContext
import ProviderLLMManager
import ProviderLifecycleHooks
import ProviderLogo
import ProviderMenuBar
import ProviderMessage
import ProviderMessageRendering
import ProviderMessageSender
import ProviderMessageStreaming
import ProviderNetwork
import ProviderPluginControl
import ProviderPluginManaging
import ProviderProject
import ProviderPromptSuggestion
import ProviderRailView
import ProviderRootView
import ProviderSettingView
import ProviderSkill
import ProviderStorage
import ProviderToast
import ProviderToolbar
import ProviderToolManager
import WorkbenchRootView

/// App 域 Provider 栈的宿主配置。
///
/// 共享包负责「装哪些 Provider、怎么接线」；宿主只声明自己的身份相关部分：
/// 数据根目录、基础设施插件 id、历史数据兼容映射，以及只有宿主才有的 Provider
/// （根视图实现、宿主自持的本地契约包等）。
public struct HostAppProviderConfiguration {
    /// 数据根目录覆盖（UI 测试隔离等）；nil 表示默认 Application Support。
    public var dataRootDirectory: URL?

    /// 插件启用状态存储的插件 id。
    public var stateStorePluginID: String

    /// 工具调用记录存储的插件 id。
    public var toolManagerPluginID: String

    /// IdleTime 持久化目录名（必须与 IdleTime 插件自身 id 一致）。
    public var idleTimePluginID: String

    /// 新插件 id → 旧插件 id 的兼容映射：读不到新数据时回退旧 id。
    public var legacyPluginIDAliases: [String: String]

    /// 基础设施目录迁移（插件 id → 旧目录名）。
    public var legacyDirectoryMigrations: [String: [String]]

    /// 宿主根视图实现；nil 时用共享工作台根视图。
    public var makeRootViewProvider: (@MainActor () -> any RootViewProviding)?

    /// 宿主自持 Provider 的注册钩子（共享包不认识的契约包由宿主在这里注册）。
    public var registerAdditionalProviders: (@MainActor (KernelCoreContainer) throws -> Void)?

    public init(
        dataRootDirectory: URL? = nil,
        stateStorePluginID: String = "com.coffic.lumi.plugin.plugin-manager",
        toolManagerPluginID: String = "com.coffic.lumi.plugin.tool-manager",
        idleTimePluginID: String = "com.coffic.lumi.plugin.idle-time",
        legacyPluginIDAliases: [String: String] = DefaultProviderFactory.pluginIDAliases,
        legacyDirectoryMigrations: [String: [String]] = [
            "com.coffic.lumi.plugin.plugin-manager": ["PluginManager"],
            "com.coffic.lumi.plugin.tool-manager": ["ToolManager"],
        ],
        makeRootViewProvider: (@MainActor () -> any RootViewProviding)? = nil,
        registerAdditionalProviders: (@MainActor (KernelCoreContainer) throws -> Void)? = nil
    ) {
        self.dataRootDirectory = dataRootDirectory
        self.stateStorePluginID = stateStorePluginID
        self.toolManagerPluginID = toolManagerPluginID
        self.idleTimePluginID = idleTimePluginID
        self.legacyPluginIDAliases = legacyPluginIDAliases
        self.legacyDirectoryMigrations = legacyDirectoryMigrations
        self.makeRootViewProvider = makeRootViewProvider
        self.registerAdditionalProviders = registerAdditionalProviders
    }
}

/// 默认 `ProviderFactory` 实现：产出并接线 App 域 Provider 栈。
///
/// 会话 / 消息 / LLM / 工具 / AgentLoop 这条链路的所有依赖注入都在这里完成，
/// 宿主不需要再自己拼这批 Provider。
@MainActor
public struct DefaultProviderFactory: ProviderFactory {
    nonisolated static let logger = Logger(subsystem: "com.coffic.lumi.factory", category: "providers")

    /// 共享内核基础设施的历史插件 id 映射（宿主可用配置覆盖）。
    nonisolated public static let pluginIDAliases: [String: String] = [
        "com.coffic.lumi.plugin.plugin-manager": "com.coffic.lumi.plugin.plugin-manager",
        "com.coffic.lumi.plugin.caffeinate": "Caffeinate",
    ]

    private let configuration: HostAppProviderConfiguration

    public init(configuration: HostAppProviderConfiguration = HostAppProviderConfiguration()) {
        self.configuration = configuration
    }

    public init(dataRootDirectory: URL?) {
        self.init(configuration: HostAppProviderConfiguration(dataRootDirectory: dataRootDirectory))
    }

    // MARK: - Provider 产出

    public func makeStorageProvider() -> any StorageProviding {
        DefaultStorageProvider(dataRootDirectory: configuration.dataRootDirectory)
    }

    public func makeDiskCacheProvider() -> any DiskCacheProviding {
        DefaultDiskCacheProvider()
    }

    public func makeContentViewProvider() -> any ContentViewProviding {
        DefaultContentViewProviding()
    }

    public func makeChatSectionProvider() -> any ChatSectionProviding {
        DefaultChatSectionProviding()
    }

    public func makeMessageProvider() -> any MessageManaging {
        DefaultMessageManager()
    }

    public func makeAgentLoopProvider(
        messages: any MessageManaging,
        llmManager: any LLMManaging,
        toolManager: any ToolManagerProviding,
        streaming: any MessageStreamingProviding,
        conversations: any ConversationManaging
    ) -> any AgentLoopProviding {
        DefaultAgentLoopProvider(
            messages: messages,
            llmManager: llmManager,
            toolManager: toolManager,
            streaming: streaming,
            conversations: conversations
        )
    }

    public func makeLLMProvider() -> any SuperLLMProvider {
        DefaultLLMProviding()
    }

    public func makeLLMProviderManagerProvider() -> any LLMManaging {
        DefaultLLMManager()
    }

    public func makeMessageSenderProvider(
        conversations: any ConversationManaging,
        messages: any MessageManaging,
        agentLoop: any AgentLoopProviding
    ) -> any MessageSendingProviding {
        DefaultMessageSender(
            conversations: conversations,
            messages: messages,
            agentLoop: agentLoop
        )
    }

    public func makeConversationProvider() -> any ConversationManaging {
        DefaultConversationManager()
    }

    public func makeDocsViewProvider() -> any DocsViewProviding {
        DefaultDocsViewProviding()
    }

    public func makeMenuBarProvider() -> any MenuBarProviding {
        DefaultMenuBarProviding()
    }

    public func makeLogoProvider() -> any LogoProviding {
        DefaultLogoProviding()
    }

    public func makeProjectProvider() -> any ProjectProviding {
        DefaultProjectProvider()
    }

    public func makeToastProvider() -> any ToastProviding {
        DefaultToastProviding()
    }

    public func makeNetworkProvider() -> any NetworkProviding {
        DefaultNetworkProviding()
    }

    public func makeToolbarProvider() -> any ToolbarProviding {
        DefaultToolbarProviding()
    }

    public func makeRootViewProvider() -> any RootViewProviding {
        configuration.makeRootViewProvider?() ?? WorkbenchRootViewProviding(layout: .standard)
    }

    public func makeActivityBarProvider() -> any ActivityBarProviding {
        DefaultActivityBarProviding()
    }

    public func makeRailViewProvider() -> any RailViewProviding {
        DefaultRailViewProviding()
    }

    public func makeSettingViewProvider() -> any SettingViewProviding {
        DefaultSettingViewProviding()
    }

    public func makeToolManagerProvider() -> any ToolManagerProviding {
        DefaultToolManagerProviding()
    }

    public func makeConversationInputProvider() -> any ConversationInputProviding {
        DefaultConversationInputProvider()
    }

    public func makeConversationInputBlockProvider() -> any ConversationInputBlockProviding {
        DefaultConversationInputBlockProvider()
    }

    public func makeMessageStreamingProvider() -> any MessageStreamingProviding {
        DefaultMessageStreamingProviding()
    }

    public func makeMessageRenderingProvider() -> any MessageRenderingProviding {
        DefaultMessageRenderingProviding()
    }

    public func makeToolCallRenderingProvider() -> any ToolCallRenderingProviding {
        DefaultToolCallRenderingProviding()
    }

    public func makePromptSuggestionProvider() -> any PromptSuggestionProviding {
        DefaultPromptSuggestionProvider()
    }

    public func makeCommandProvider() -> any CommandProviding {
        DefaultCommandProviding()
    }

    public func makeIdleTimeProvider(storage: any StorageProviding) -> any IdleTimeProviding {
        // 事件持久化 + 休息窗口推断，数据目录遵循 Storage 约定
        // （<数据根目录>/<IdleTime 插件 id>/）。
        IdleTimeService(
            store: IdleActivityStore(
                directoryURL: storage.pluginDataDirectory(for: configuration.idleTimePluginID)
            )
        )
    }

    public func makePluginControlProvider(kernel: KernelCoreContainer) -> any PluginControlling {
        DefaultPluginControlling(kernel: kernel)
    }

    public func makePluginManagingProvider(
        kernel: KernelCoreContainer,
        controlling: any PluginControlling
    ) -> any PluginManaging {
        DefaultPluginManager(kernel: kernel, controlling: controlling)
    }

    public func makeLifecycleHooksProvider() -> any LifecycleHooksProviding {
        DefaultLifecycleHooksProvider()
    }

    public func makeSkillProvider() -> any SkillProviding {
        DefaultSkillProvider()
    }

    public func makeAgentRuleProvider() -> any AgentRuleProviding {
        DefaultAgentRuleProvider()
    }

    public func makeDeveloperModeProvider() -> any DeveloperModeProviding {
        DefaultDeveloperModeProviding()
    }

    // MARK: - Provider 注册

    /// 已存在同类型 Provider 时跳过注册。
    ///
    /// `KernelCore.registerProvider` 对重复注册直接抛错，而共享宿主基线会先于本
    /// 方法注册同一批区域 Provider。跳过而非覆盖：基线实例由宿主生命周期持有。
    private func registerIfAbsent<T>(
        _ kernel: KernelCoreContainer,
        _ type: T.Type,
        _ provider: T
    ) throws {
        if kernel.resolveProvider(type) != nil { return }
        try kernel.registerProvider(type, provider)
    }

    /// 装配并注册全部 App 域 Provider，完成依赖接线。
    ///
    /// 与共享宿主基线同名的区域 Provider 走 `registerIfAbsent`：宿主侧实现只在
    /// 独立装配（无清单、单测）时生效，经清单装配时保留基线实例。
    public func registerProviders(into kernel: KernelCoreContainer) throws {
        try registerIfAbsent(kernel, (any StorageProviding).self, makeStorageProvider())
        try registerIfAbsent(kernel, (any DiskCacheProviding).self, makeDiskCacheProvider())

        // 必须在启动插件之前注入，使 registerPlugin 能读取用户的禁用状态。
        if let storage = kernel.resolveProvider((any StorageProviding).self) {
            HostPluginMigration.migrateInfrastructure(
                storage: storage,
                migrations: configuration.legacyDirectoryMigrations,
                logger: Self.logger
            )
            if kernel.stateStore == nil {
                kernel.stateStore = PluginEnabledStateStore(
                    pluginDirectory: storage.pluginDataDirectory(for: configuration.stateStorePluginID)
                )
            }
            if kernel.legacyPluginIDAliases.isEmpty {
                kernel.legacyPluginIDAliases = configuration.legacyPluginIDAliases
            }
        }

        try registerIfAbsent(kernel, (any ContentViewProviding).self, makeContentViewProvider())
        try kernel.registerProvider((any ChatSectionProviding).self, makeChatSectionProvider())

        let conversations = makeConversationProvider()
        try kernel.registerProvider((any ConversationManaging).self, conversations)

        let messages = makeMessageProvider()
        try kernel.registerProvider((any MessageManaging).self, messages)

        // 上下文 Provider 是 AgentLoop 获取 LLM 消息的唯一入口：先注册透传实现，
        // 后续由上下文压缩插件替换为摘要实现，插件缺失时保持完整历史行为。
        try kernel.registerProvider(
            (any LLMContextProviding).self,
            PassthroughLLMContextProvider(messages: messages)
        )

        try kernel.registerProvider((any SuperLLMProvider).self, makeLLMProvider())

        // 流式输出 store：先于 AgentLoop 注册，供回合循环写入临时行。
        try kernel.registerProvider(
            (any MessageStreamingProviding).self,
            makeMessageStreamingProvider()
        )

        // 生命周期钩子管理器：AgentLoop / 插件在各生命周期点挂载钩子。
        try kernel.registerProvider(
            (any LifecycleHooksProviding).self,
            makeLifecycleHooksProvider()
        )

        // LLM 供应商管理器自身即 `LLMProviding`，AgentLoop 直接注入它。
        let providerManager = makeLLMProviderManagerProvider()
        try kernel.registerProvider((any LLMManaging).self, providerManager)

        let toolManager = makeToolManagerProvider()
        if let storage = kernel.resolveProvider((any StorageProviding).self),
           let defaultToolManager = toolManager as? DefaultToolManagerProviding {
            defaultToolManager.recordStore = ToolCallRecordStore(
                databaseRootURL: storage.pluginDataDirectory(for: configuration.toolManagerPluginID)
            )
        }
        try kernel.registerProvider((any ToolManagerProviding).self, toolManager)

        guard let streaming = kernel.resolveProvider((any MessageStreamingProviding).self) else {
            // 上面已注册，缺失只可能是内核被外部改动；此时 AgentLoop 无法构造。
            return
        }
        let agentLoop = makeAgentLoopProvider(
            messages: messages,
            llmManager: providerManager,
            toolManager: toolManager,
            streaming: streaming,
            conversations: conversations
        )
        if let lifecycleHooks = kernel.resolveProvider((any LifecycleHooksProviding).self) {
            agentLoop.setLifecycleHooks(lifecycleHooks)
        }
        try kernel.registerProvider((any AgentLoopProviding).self, agentLoop)

        // 输入插件通过自己的窄播观察器消费文本、光标和高度等高频状态。
        try kernel.registerProvider(
            (any ConversationInputProviding).self,
            makeConversationInputProvider()
        )
        // 跨插件递交的折叠内容块（如编辑器选区发送到对话）由输入插件消费。
        try kernel.registerProvider(
            (any ConversationInputBlockProviding).self,
            makeConversationInputBlockProvider()
        )
        try kernel.registerProvider((any MessageRenderingProviding).self, makeMessageRenderingProvider())
        try kernel.registerProvider((any ToolCallRenderingProviding).self, makeToolCallRenderingProvider())
        try kernel.registerProvider((any PromptSuggestionProviding).self, makePromptSuggestionProvider())

        guard let storage = kernel.resolveProvider((any StorageProviding).self) else {
            throw KernelCoreError.providerNotRegistered(type: (any StorageProviding).self)
        }
        try kernel.registerProvider((any CommandProviding).self, makeCommandProvider())
        try kernel.registerProvider((any IdleTimeProviding).self, makeIdleTimeProvider(storage: storage))
        try registerIfAbsent(
            kernel,
            (any PluginControlling).self,
            makePluginControlProvider(kernel: kernel)
        )
        // 插件管理：基于真实 PluginControlling 实例装配，二者共享同一内核状态。
        let pluginControlling = kernel.resolveProvider((any PluginControlling).self)
        try registerIfAbsent(
            kernel,
            (any PluginManaging).self,
            makePluginManagingProvider(
                kernel: kernel,
                controlling: pluginControlling ?? DefaultPluginControlling(kernel: kernel)
            )
        )
        try registerIfAbsent(kernel, (any DocsViewProviding).self, makeDocsViewProvider())
        try registerIfAbsent(kernel, (any MenuBarProviding).self, makeMenuBarProvider())
        try registerIfAbsent(kernel, (any LogoProviding).self, makeLogoProvider())
        try kernel.registerProvider((any ProjectProviding).self, makeProjectProvider())
        try registerIfAbsent(kernel, (any ToastProviding).self, makeToastProvider())
        try kernel.registerProvider((any NetworkProviding).self, makeNetworkProvider())
        try registerIfAbsent(kernel, (any ToolbarProviding).self, makeToolbarProvider())
        try registerIfAbsent(kernel, (any ActivityBarProviding).self, makeActivityBarProvider())
        try registerIfAbsent(kernel, (any RailViewProviding).self, makeRailViewProvider())
        try registerIfAbsent(kernel, (any SettingViewProviding).self, makeSettingViewProvider())
        // Skill / Agent Rule / 开发者模式：必须早于插件 boot，插件才能在 onBoot 解析到。
        try kernel.registerProvider((any SkillProviding).self, makeSkillProvider())
        try kernel.registerProvider((any AgentRuleProviding).self, makeAgentRuleProvider())
        try kernel.registerProvider((any DeveloperModeProviding).self, makeDeveloperModeProvider())

        try configuration.registerAdditionalProviders?(kernel)
    }
}
