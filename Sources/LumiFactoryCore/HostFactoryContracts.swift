import Foundation
import KernelCore
import KitLLM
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
import SwiftUI

/// 产出插件目录的工厂协议。
///
/// 宿主用它声明「这个 App 装哪些插件」；`KernelFactory` / `KernelAssembler`
/// 负责把目录交给内核启动。
@MainActor
public protocol PluginFactory {
    /// 产出要启动的全部插件。
    func makePlugins() -> [any SuperPlugin]

    /// Provider 注册完成、插件启动之前调用一次。
    ///
    /// 供需要在 `makePlugins()` 之后才能拿到内核容器的宿主逻辑使用：
    /// `makePlugins()` 早于 `registerProviders`，此刻 Provider 尚未就位。
    func didRegisterProviders(in kernel: KernelCoreContainer)
}

extension PluginFactory {
    public func didRegisterProviders(in kernel: KernelCoreContainer) {}
}

/// 按显式白名单裁剪插件目录。
///
/// 专用 App 可以只保留一份白名单而复用同一套目录；裁剪发生在内核启动之前，
/// 被排除的插件既不会 boot 也不会发布任何 UI 贡献。
@MainActor
public struct SelectedPluginFactory: PluginFactory {
    private let base: any PluginFactory
    public let allowedPluginIDs: Set<String>

    public init(allowedPluginIDs: Set<String>, base: any PluginFactory) {
        self.allowedPluginIDs = allowedPluginIDs
        self.base = base
    }

    public func makePlugins() -> [any SuperPlugin] {
        base.makePlugins().filter { allowedPluginIDs.contains($0.id) }
    }

    public func didRegisterProviders(in kernel: KernelCoreContainer) {
        base.didRegisterProviders(in: kernel)
    }
}

/// 产出各种 Provider 实现的工厂协议。
///
/// 集中管理 Provider 的构造逻辑；`KernelFactory` 直接调用它产出各 Provider
/// 并注册进 KernelCore。宿主可实现该协议覆盖个别 Provider 的产出逻辑。
@MainActor
public protocol ProviderFactory {
    func makeStorageProvider() -> any StorageProviding
    func makeDiskCacheProvider() -> any DiskCacheProviding
    func makeContentViewProvider() -> any ContentViewProviding
    func makeChatSectionProvider() -> any ChatSectionProviding
    func makeConversationProvider() -> any ConversationManaging
    func makeMessageProvider() -> any MessageManaging
    func makeAgentLoopProvider(
        messages: any MessageManaging,
        llmManager: any LLMManaging,
        toolManager: any ToolManagerProviding,
        streaming: any MessageStreamingProviding,
        conversations: any ConversationManaging
    ) -> any AgentLoopProviding
    func makeLLMProvider() -> any SuperLLMProvider
    func makeMessageSenderProvider(
        conversations: any ConversationManaging,
        messages: any MessageManaging,
        agentLoop: any AgentLoopProviding
    ) -> any MessageSendingProviding

    /// 产出 LLM 供应商管理器（注册表 + 选中持久化 + 路由发送）。
    func makeLLMProviderManagerProvider() -> any LLMManaging

    func makeDocsViewProvider() -> any DocsViewProviding
    func makeMenuBarProvider() -> any MenuBarProviding
    func makeLogoProvider() -> any LogoProviding
    func makeProjectProvider() -> any ProjectProviding
    func makeToastProvider() -> any ToastProviding
    func makeNetworkProvider() -> any NetworkProviding
    func makeToolbarProvider() -> any ToolbarProviding
    func makeRootViewProvider() -> any RootViewProviding
    func makeActivityBarProvider() -> any ActivityBarProviding
    func makeRailViewProvider() -> any RailViewProviding
    func makeSettingViewProvider() -> any SettingViewProviding
    func makeToolManagerProvider() -> any ToolManagerProviding
    func makeConversationInputProvider() -> any ConversationInputProviding
    func makeConversationInputBlockProvider() -> any ConversationInputBlockProviding
    func makeMessageStreamingProvider() -> any MessageStreamingProviding
    func makeMessageRenderingProvider() -> any MessageRenderingProviding
    func makeToolCallRenderingProvider() -> any ToolCallRenderingProviding
    func makePromptSuggestionProvider() -> any PromptSuggestionProviding
    func makeCommandProvider() -> any CommandProviding
    func makeIdleTimeProvider(storage: any StorageProviding) -> any IdleTimeProviding
    func makePluginControlProvider(kernel: KernelCoreContainer) -> any PluginControlling
    func makePluginManagingProvider(
        kernel: KernelCoreContainer,
        controlling: any PluginControlling
    ) -> any PluginManaging

    /// 产出 `LifecycleHooksProviding` 实现（统一管理生命周期钩子）。
    func makeLifecycleHooksProvider() -> any LifecycleHooksProviding

    /// 产出插件技能贡献注册表。
    func makeSkillProvider() -> any SkillProviding

    /// 产出 Agent 规则贡献注册表。
    func makeAgentRuleProvider() -> any AgentRuleProviding

    /// 产出运行时开发者模式开关。
    func makeDeveloperModeProvider() -> any DeveloperModeProviding

    /// 装配并注册全部 Provider 到内核。
    ///
    /// 实现方负责按依赖顺序创建各 Provider 并调用 `kernel.registerProvider`，
    /// 完成 Provider 间的接线（AgentLoop 依赖注入、生命周期钩子等）。
    ///
    /// - Throws: `KernelCoreError.providerAlreadyRegistered` — 同类型重复注册时。
    func registerProviders(into kernel: KernelCoreContainer) throws
}

/// 产出视图的工厂协议。
///
/// 视图组装全部委托给 `ViewFactory`；宿主可实现该协议覆盖组装逻辑
/// （如注入额外的浮层、替换设置侧边栏头部等）。
@MainActor
public protocol ViewFactory {
    /// 使用已装配的内核组装完整主视图。
    func makeMainView(kernel: KernelCoreContainer) throws -> AnyView

    /// 使用已装配的内核返回设置视图。
    func makeSettingsView(kernel: KernelCoreContainer) throws -> AnyView
}
