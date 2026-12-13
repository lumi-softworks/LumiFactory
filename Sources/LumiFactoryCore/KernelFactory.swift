import Foundation
import KernelCore
import OSLog
import ProviderChatSection
import ProviderProject
import ProviderRootView
import ProviderSettingView
import ProviderStorage
import ProviderTheme
import SwiftUI
import WorkbenchRootView

/// 独立装配入口：不经过 `HostManifest` 的装配流水线（单测、headless 入口、工具脚本用）。
///
/// 宿主 App 走 `Factory.app(...)` 链式清单；本入口保留同一套 Provider / Plugin
/// 目录语义，供需要直接拿内核容器的场景使用。
@MainActor
public enum KernelFactory {
    nonisolated static let logger = Logger(subsystem: "com.coffic.lumi.factory", category: "kernel-factory")

    /// 把 Finder / Dock / Launch Services / URL scheme 收到的路径交给内核。
    ///
    /// 目录保持「切换当前项目」的语义；文件交给宿主提供的 `openFile`
    /// （共享包不认识宿主自持的外部文件契约）。
    @discardableResult
    public static func openExternalPath(
        _ path: String,
        kernel: KernelCoreContainer,
        openFile: @MainActor (URL) -> Bool = { _ in false }
    ) async -> Bool {
        let normalizedPath = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            .resolvingSymlinksInPath()
            .standardizedFileURL
            .path
        guard !normalizedPath.isEmpty,
              FileManager.default.fileExists(atPath: normalizedPath) else {
            return false
        }

        var isDirectory: ObjCBool = false
        FileManager.default.fileExists(atPath: normalizedPath, isDirectory: &isDirectory)
        if isDirectory.boolValue {
            guard let project = kernel.resolveProvider((any ProjectProviding).self) else {
                return false
            }
            do {
                try await project.openProject(at: normalizedPath, reason: .externalOpen)
                return true
            } catch {
                return false
            }
        }

        return openFile(URL(fileURLWithPath: normalizedPath))
    }

    /// 创建内核，装配 Provider 并启动插件目录。
    ///
    /// - Throws: `KernelCoreError.providerAlreadyRegistered` — 同类型重复注册时。
    public static func makeKernel(
        providerFactory: any ProviderFactory,
        pluginFactory: any PluginFactory,
        additionalPlugins: [any SuperPlugin] = [],
        chatPaneID: String? = nil
    ) throws -> KernelCoreContainer {
        let kernel = KernelCoreContainer()
        try providerFactory.registerProviders(into: kernel)
        // Provider 就位后回填宿主工厂，使依赖容器的闭包能在插件启动后正常解析。
        pluginFactory.didRegisterProviders(in: kernel)

        let plugins = makePlugins(
            providerFactory: providerFactory,
            pluginFactory: pluginFactory,
            additionalPlugins: additionalPlugins
        )
        if let storage = kernel.resolveProvider((any StorageProviding).self) {
            HostPluginMigration.migratePlugins(plugins, storage: storage, logger: logger)
        }

        try kernel.start(plugins: plugins)
        resetSettingsSelectionToFirstEntry(in: kernel)
        wireRegions(kernel: kernel, chatPaneID: chatPaneID)
        return kernel
    }

    /// 异步插件目录的装配入口（需要数据库迁移、进程启动或网络准备的插件走这里）。
    public static func makeKernelAsync(
        providerFactory: any ProviderFactory,
        pluginFactory: any PluginFactory,
        additionalPlugins: [any SuperPlugin] = [],
        chatPaneID: String? = nil
    ) async throws -> KernelCoreContainer {
        let kernel = KernelCoreContainer()
        try providerFactory.registerProviders(into: kernel)
        pluginFactory.didRegisterProviders(in: kernel)

        let plugins = makePlugins(
            providerFactory: providerFactory,
            pluginFactory: pluginFactory,
            additionalPlugins: additionalPlugins
        )
        if let storage = kernel.resolveProvider((any StorageProviding).self) {
            HostPluginMigration.migratePlugins(plugins, storage: storage, logger: logger)
        }

        try await kernel.startAsync(plugins: plugins)
        resetSettingsSelectionToFirstEntry(in: kernel)
        wireRegions(kernel: kernel, chatPaneID: chatPaneID)
        return kernel
    }

    /// 组装完整插件目录：`RootViewPlugin` + 工厂目录 + 宿主附加插件。
    ///
    /// - Important: `RootViewPlugin` 必须在目录里——它在 `onBoot` 时注册
    ///   `RootViewProviding`，没有它，后续插件解析不到该 Provider 会在 `onBoot` 抛错。
    public static func makePlugins(
        providerFactory: any ProviderFactory,
        pluginFactory: any PluginFactory,
        additionalPlugins: [any SuperPlugin] = []
    ) -> [any SuperPlugin] {
        [RootViewPlugin(provider: providerFactory.makeRootViewProvider())]
            + pluginFactory.makePlugins()
            + additionalPlugins
    }

    // MARK: - 视图组装

    public static func makeMainView(
        kernel: KernelCoreContainer,
        viewFactory: any ViewFactory
    ) throws -> AnyView {
        try viewFactory.makeMainView(kernel: kernel)
    }

    public static func makeSettingsView(
        kernel: KernelCoreContainer,
        viewFactory: any ViewFactory
    ) throws -> AnyView {
        try viewFactory.makeSettingsView(kernel: kernel)
    }

    // MARK: - 装配期接线

    /// 装配期区域接线：主题桥接 + 聊天分栏。
    ///
    /// 必须在插件启动完成后执行（`ConversationManaging` 已被插件替换为最终实例），
    /// 且不能放在 SwiftUI body 求值期——向 `@Published` 字段写入会触发
    /// "Publishing changes from within view updates"。
    private static func wireRegions(kernel: KernelCoreContainer, chatPaneID: String?) {
        if let theme = kernel.resolveProvider((any ProviderTheme.ThemeProviding).self) {
            HostThemeSynchronizer.sync(theme)
        }
        if let chatPaneID {
            HostChatPaneWiring.wire(kernel: kernel, id: chatPaneID)
        }
    }

    /// 设置窗口默认选中 order 最小的入口。
    ///
    /// `addEntries` 的「选中为空则锁定为当时列表第一个」语义会让最先注册入口的
    /// 插件意外成为默认选中，与「默认选中第一个（通用）」的设计意图相悖。
    public static func resetSettingsSelectionToFirstEntry(in kernel: KernelCoreContainer) {
        guard let settings = kernel.resolveProvider((any SettingViewProviding).self),
              let firstID = settings.entries.first?.id,
              settings.selectedEntryID != firstID
        else { return }
        settings.selectEntry(id: firstID)
    }

    /// UI 测试专用的隔离数据根目录（仅 DEBUG）。
    ///
    /// 由**显式开关** `--lumi-ui-testing-isolated-storage` 启用，而不是复用
    /// `--lumi-ui-testing`：后者已被既有的 UI 测试使用，它们依赖真实供应商配置
    /// 与磁盘 models.json，连带重定向存储属于行为回归。
    ///
    /// - Note: 不隔离 UserDefaults；每次启动使用独立子目录，测试之间互不污染。
    public static func uiTestingDataRootDirectory() -> URL? {
        #if DEBUG
        guard ProcessInfo.processInfo.arguments.contains(
            "--lumi-ui-testing-isolated-storage"
        ) else { return nil }
        return FileManager.default.temporaryDirectory
            .appendingPathComponent("LumiUITestingData", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        #else
        return nil
        #endif
    }
}
