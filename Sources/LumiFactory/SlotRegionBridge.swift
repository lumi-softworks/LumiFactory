import Foundation
import KernelCore
import OSLog
import ProviderActivityBar
import ProviderContentView
import ProviderDocsView
import ProviderMobileTabBar
import ProviderRailView
import ProviderRootView
import ProviderSettingView
import ProviderSlots
import ProviderStatusBar
import ProviderToolbar
import SwiftUI
import WorkbenchRootView

/// 区块 Provider 的兜底注册。
///
/// 基线 Provider（`KernelAssembler.registerBaselineProviders`）只装跨 App
/// 完全一致的那批；Rail / 状态栏 / 底部标签是宿主可选区块，声明了才注册，
/// 宿主与插件自己注册过的不覆盖。
@MainActor
enum FactoryRegionProviders {
    static func register(regions: [FactoryRegion], kernel: KernelCoreContainer) throws {
        if regions.contains(.rail), !kernel.isProviderRegistered((any RailViewProviding).self) {
            try kernel.registerHostProvider((any RailViewProviding).self, DefaultRailViewProviding())
        }
        if regions.contains(.statusBar), !kernel.isProviderRegistered((any StatusBarProviding).self) {
            try kernel.registerHostProvider((any StatusBarProviding).self, DefaultStatusBarProviding())
        }
        if regions.contains(.bottomTabs), !kernel.isProviderRegistered((any MobileTabBarProviding).self) {
            try kernel.registerHostProvider(
                (any MobileTabBarProviding).self,
                DefaultMobileTabBarProviding()
            )
        }
    }
}

/// 槽位 → 区块桥：把语义槽位的贡献落到宿主声明的物理区块。
///
/// 桥只做三件事：
/// 1. 装配期把区块 Provider 的视图挂到根视图区域（写入必须发生在装配期，
///    视图侧只做纯读取）；
/// 2. 观察槽位注册表，按声明的区块增量同步贡献（撤回旧 id、注入新贡献）；
/// 3. 入口激活时把入口内容装进主内容区，并回调贡献方自己的激活 / 失活闭包。
///
/// 宿主没声明的区块对应的槽位贡献会被忽略——布局是宿主的决策，插件无权决定。
@MainActor
final class SlotRegionBridge {
    nonisolated static let logger = Logger(subsystem: "com.coffic.lumi.factory", category: "slots")

    private static var active: [ObjectIdentifier: SlotRegionBridge] = [:]

    private let kernel: KernelCoreContainer
    private let regions: Set<FactoryRegion>
    private let customRegions: [FactoryCustomRegion]
    private let contentAccessibilityIdentifier: String?

    private var slotHandle: (any SlotObserverHandle)?
    private var activeEntryID: String?

    private var appliedEntryIDs: Set<String> = []
    private var appliedToolbarIDs: Set<String> = []
    private var appliedNavigationBarIDs: Set<String> = []
    private var appliedRailTabIDs: Set<String> = []
    private var appliedRailSectionIDs: Set<String> = []
    private var appliedRailBottomIDs: Set<String> = []
    private var appliedStatusIDs: Set<String> = []
    private var appliedSettingIDs: Set<String> = []
    private var appliedDocIDs: Set<String> = []
    private var appliedOverlayIDs: Set<String> = []
    private var appliedTabIDs: Set<String> = []

    init(
        kernel: KernelCoreContainer,
        regions: [FactoryRegion],
        customRegions: [FactoryCustomRegion],
        contentAccessibilityIdentifier: String? = nil
    ) {
        self.kernel = kernel
        self.regions = Set(regions)
        self.customRegions = customRegions
        self.contentAccessibilityIdentifier = contentAccessibilityIdentifier
    }

    /// 内核销毁时释放观察句柄。
    static func release(for kernel: KernelCoreContainer) {
        active.removeValue(forKey: ObjectIdentifier(kernel))?.stop()
    }

    func start() {
        Self.active[ObjectIdentifier(kernel)] = self
        installRegionViews()
        for region in customRegions {
            region.install(kernel)
        }

        guard let slots = kernel.resolveProvider((any SlotProviding).self) else {
            Self.logger.error("SlotProviding 未注册；槽位贡献不会落到任何区块")
            return
        }
        sync(slots: slots)
        slotHandle = slots.addSlotObserver { [weak self] _ in
            guard let self, let slots = self.kernel.resolveProvider((any SlotProviding).self) else { return }
            self.sync(slots: slots)
        }
    }

    func stop() {
        slotHandle?.cancel()
        slotHandle = nil
    }

    // MARK: - 装配期区域接线

    private func installRegionViews() {
        guard let root = kernel.resolveProvider((any RootViewProviding).self) else {
            Self.logger.error("RootViewProviding 未注册；区块视图无处可挂")
            return
        }

        #if os(macOS)
        if regions.contains(.toolbar), let toolbar = kernel.resolveProvider((any ToolbarProviding).self) {
            root.setToolbarView(toolbar.makeToolbarView())
        }
        #endif

        if regions.contains(.activityBar),
           let activityBar = kernel.resolveProvider((any ActivityBarProviding).self) {
            if let workbench = root as? WorkbenchRootViewProviding {
                workbench.setActivityBarProvider(activityBar)
            } else {
                root.setActivityBarView(activityBar.makeActivityBarView())
            }
        }

        if regions.contains(.rail), let rail = kernel.resolveProvider((any RailViewProviding).self) {
            root.setRailView(rail.makeRailView())
            root.setRailViewVisible(rail.hasVisibleTabs)
            root.bindRailViewVisibility(to: rail)
            root.bindRailViewWidth(to: rail, onResize: rail.saveCurrentWidth)
        }

        if regions.contains(.statusBar),
           let statusBar = kernel.resolveProvider((any StatusBarProviding).self) {
            root.setView(statusBar.makeStatusBarView(), for: .statusBar)
        }

        // 主内容区只挂一次容器：内容切换走 `ContentViewProviding`，
        // 根视图的注入守卫只比较「有无值」，重复注入同一容器不会刷新。
        if regions.contains(.content),
           let content = kernel.resolveProvider((any ContentViewProviding).self) {
            let container = content.makeContentView()
            root.setContentView(
                contentAccessibilityIdentifier.map {
                    AnyView(container.accessibilityIdentifier($0))
                } ?? AnyView(container)
            )
        }
    }

    /// 把内容装进主内容区。
    ///
    /// 有 `ContentViewProviding` 时走它（插件既有的内容通道，且根视图的注入
    /// 守卫会把第二次非 nil 注入挡掉）；没有时退回根视图直写。
    private func installContent(_ view: AnyView) {
        if let content = kernel.resolveProvider((any ContentViewProviding).self) {
            content.setContentView(view)
        } else if let root = kernel.resolveProvider((any RootViewProviding).self) {
            root.setContentView(view)
        }
    }

    // MARK: - 同步

    private func sync(slots: any SlotProviding) {
        syncEntries(slots: slots)
        #if os(macOS)
        syncToolbar(slots: slots)
        #endif
        #if os(iOS) || os(visionOS)
        syncNavigationBar(slots: slots)
        #endif
        syncRail(slots: slots)
        syncStatusBar(slots: slots)
        syncSettings(slots: slots)
        syncDocs(slots: slots)
        syncOverlays(slots: slots)
        syncContent(slots: slots)

        for region in customRegions {
            region.onChange(kernel, slots.contributions(in: region.slot))
        }
    }

    private func syncEntries(slots: any SlotProviding) {
        let contributions = slots.contributions(in: .entry)

        #if os(macOS)
        if regions.contains(.activityBar),
           let activityBar = kernel.resolveProvider((any ActivityBarProviding).self) {
            let ids = Set(contributions.map(\.id))
            let stale = appliedEntryIDs.subtracting(ids)
            if !stale.isEmpty { activityBar.removeItems(ids: stale) }

            let items = contributions.compactMap { contribution -> ActivityBarItem? in
                guard case let .entry(title, systemImage, _, _, _) = contribution.payload else { return nil }
                return ActivityBarItem(
                    id: contribution.id,
                    title: title,
                    systemImage: systemImage,
                    order: contribution.order,
                    ownerPluginID: contribution.ownerPluginID,
                    preservesContentFooter: contribution.preservesContentFooter,
                    preservesContentHeader: contribution.preservesContentHeader,
                    onActivationChanged: { [weak self] state in
                        self?.handleEntryActivation(id: contribution.id, state: state, slots: slots)
                    }
                )
            }
            if !items.isEmpty { activityBar.addItems(items) }
            appliedEntryIDs = ids

            // 贡献集合变化后重新对齐激活态：原激活入口被撤回时清空，
            // 没有任何激活入口时默认激活第一个，避免内容区空着。
            if let active = activeEntryID, ids.contains(active) {
                if activityBar.activeItemID != active { activityBar.activateItem(id: active) }
            } else {
                activeEntryID = nil
                if let first = contributions.first { activityBar.activateItem(id: first.id) }
            }
            return
        }
        #endif

        #if os(iOS) || os(visionOS)
        if regions.contains(.bottomTabs),
           let tabs = kernel.resolveProvider((any MobileTabBarProviding).self) {
            let ids = Set(contributions.map(\.id))
            let stale = appliedTabIDs.subtracting(ids)
            if !stale.isEmpty { tabs.removeItems(ids: stale) }

            let items = contributions.compactMap { contribution -> MobileTabBarItem? in
                guard case let .entry(title, systemImage, makeContent, _, _) = contribution.payload
                else { return nil }
                return MobileTabBarItem(
                    id: contribution.id,
                    title: title,
                    systemImage: systemImage,
                    order: contribution.order,
                    ownerPluginID: contribution.ownerPluginID,
                    makeContent: makeContent
                )
            }
            if !items.isEmpty { tabs.addItems(items) }
            appliedTabIDs = ids
        }
        #endif
    }

    private func handleEntryActivation(
        id: String,
        state: ActivityBarItem.ActivationState,
        slots: any SlotProviding
    ) {
        let contribution = slots.contributions(in: .entry).first { $0.id == id }

        switch state {
        case .activated:
            activeEntryID = id
            if case let .entry(_, _, _, activate, _)? = contribution?.payload { activate?() }
            installEntryContent(contribution)
        case .deactivated:
            if case let .entry(_, _, _, _, deactivate)? = contribution?.payload { deactivate?() }
            if activeEntryID == id { activeEntryID = nil }
            syncContent(slots: slots)
        }
    }

    private func installEntryContent(_ contribution: SlotContribution?) {
        guard regions.contains(.content),
              case let .entry(_, _, makeContent, _, _)? = contribution?.payload
        else { return }
        installContent(makeContent())
    }

    private func syncContent(slots: any SlotProviding) {
        guard regions.contains(.content) else { return }

        if let activeID = activeEntryID,
           let contribution = slots.contributions(in: .entry).first(where: { $0.id == activeID }),
           case let .entry(_, _, makeContent, _, _) = contribution.payload {
            installContent(makeContent())
            return
        }

        guard let first = slots.contributions(in: .content).first,
              case let .item(makeView) = first.payload
        else { return }
        installContent(makeView())
    }

    #if os(macOS)
    private func syncToolbar(slots: any SlotProviding) {
        guard regions.contains(.toolbar),
              let toolbar = kernel.resolveProvider((any ToolbarProviding).self)
        else { return }

        let contributions = slots.contributions(in: .toolbarItem)
        let ids = Set(contributions.map(\.id))
        let stale = appliedToolbarIDs.subtracting(ids)
        if !stale.isEmpty { toolbar.removeToolbarItems(ids: stale) }

        let items = contributions.compactMap { contribution -> ProviderToolbar.ToolbarItem? in
            guard case let .item(makeView) = contribution.payload else { return nil }
            return ProviderToolbar.ToolbarItem(
                id: contribution.id,
                title: contribution.id,
                placement: contribution.placement.map(Self.toolbarPlacement) ?? .trailing,
                category: Self.toolbarCategory(contribution.category),
                ownerPluginID: contribution.ownerPluginID,
                order: contribution.order,
                content: { makeView() }
            )
        }
        if !items.isEmpty { toolbar.addToolbarItems(items) }
        appliedToolbarIDs = ids
    }
    #endif

    #if os(iOS) || os(visionOS)
    private func syncNavigationBar(slots: any SlotProviding) {
        guard regions.contains(.navigationBar),
              let navigationBar = kernel.resolveProvider((any IOSNavigationBarProviding).self)
        else { return }

        let contributions = slots.contributions(in: .toolbarItem)
        let ids = Set(contributions.map(\.id))
        let stale = appliedNavigationBarIDs.subtracting(ids)
        if !stale.isEmpty { navigationBar.removeNavigationBarItems(ids: stale) }

        let items = contributions.compactMap { contribution -> IOSNavigationBarItem? in
            guard case let .item(makeView) = contribution.payload else { return nil }
            return IOSNavigationBarItem(
                id: contribution.id,
                title: contribution.id,
                placement: contribution.placement.map(Self.navigationBarPlacement) ?? .trailing,
                category: Self.toolbarCategory(contribution.category),
                ownerPluginID: contribution.ownerPluginID,
                order: contribution.order,
                content: { makeView() }
            )
        }
        if !items.isEmpty { navigationBar.addNavigationBarItems(items) }
        appliedNavigationBarIDs = ids
    }
    #endif

    private func syncRail(slots: any SlotProviding) {
        guard regions.contains(.rail), let rail = kernel.resolveProvider((any RailViewProviding).self)
        else { return }

        let tabContributions = slots.contributions(in: .railTab)
        let tabIDs = Set(tabContributions.map(\.id))
        let staleTabs = appliedRailTabIDs.subtracting(tabIDs)
        if !staleTabs.isEmpty { rail.removeTabs(ids: staleTabs) }
        let tabs = tabContributions.compactMap { contribution -> RailTabItem? in
            guard case let .entry(title, systemImage, makeContent, _, _) = contribution.payload
            else { return nil }
            return RailTabItem(
                id: contribution.id,
                category: Self.railCategory(contribution.category),
                title: title,
                systemImage: systemImage,
                order: contribution.order,
                content: { makeContent() }
            )
        }
        if !tabs.isEmpty { rail.addTabs(tabs) }
        appliedRailTabIDs = tabIDs

        let sectionContributions = slots.contributions(in: .railSection)
        let sectionIDs = Set(sectionContributions.map(\.id))
        let staleSections = appliedRailSectionIDs.subtracting(sectionIDs)
        if !staleSections.isEmpty { rail.removeSections(ids: staleSections) }
        let sections = sectionContributions.compactMap { contribution -> RailSectionItem? in
            guard case let .item(makeView) = contribution.payload else { return nil }
            return RailSectionItem(id: contribution.id, order: contribution.order) { makeView() }
        }
        if !sections.isEmpty { rail.addSections(sections) }
        appliedRailSectionIDs = sectionIDs

        let bottomContributions = slots.contributions(in: .railBottomItem)
        let bottomIDs = Set(bottomContributions.map(\.id))
        let staleBottom = appliedRailBottomIDs.subtracting(bottomIDs)
        if !staleBottom.isEmpty { rail.removeBottomItems(ids: staleBottom) }
        let bottomItems = bottomContributions.compactMap { contribution -> RailBottomItem? in
            guard case let .item(makeView) = contribution.payload else { return nil }
            return RailBottomItem(id: contribution.id, order: contribution.order) { makeView() }
        }
        if !bottomItems.isEmpty { rail.addBottomItems(bottomItems) }
        appliedRailBottomIDs = bottomIDs
    }

    private func syncStatusBar(slots: any SlotProviding) {
        guard regions.contains(.statusBar),
              let statusBar = kernel.resolveProvider((any StatusBarProviding).self)
        else { return }

        let contributions = slots.contributions(in: .statusItem)
        let ids = Set(contributions.map(\.id))
        let stale = appliedStatusIDs.subtracting(ids)
        if !stale.isEmpty { statusBar.removeStatusBarItems(ids: stale) }

        let items = contributions.compactMap { contribution -> StatusBarItem? in
            guard case let .item(makeView) = contribution.payload else { return nil }
            return StatusBarItem(
                id: contribution.id,
                title: contribution.id,
                placement: contribution.placement.map(Self.statusBarPlacement) ?? .trailing,
                order: contribution.order
            ) { makeView() }
        }
        if !items.isEmpty { statusBar.addStatusBarItems(items) }
        appliedStatusIDs = ids
    }

    private func syncSettings(slots: any SlotProviding) {
        guard regions.contains(.settings),
              let settings = kernel.resolveProvider((any SettingViewProviding).self)
        else { return }

        let contributions = slots.contributions(in: .settingEntry)
        let ids = Set(contributions.map(\.id))
        let stale = appliedSettingIDs.subtracting(ids)
        if !stale.isEmpty { settings.removeEntries(ids: stale) }

        let entries = contributions.compactMap { contribution -> SettingEntryItem? in
            guard case let .entry(title, systemImage, makeContent, _, _) = contribution.payload
            else { return nil }
            return SettingEntryItem(
                id: contribution.id,
                title: title,
                systemImage: systemImage,
                order: contribution.order,
                group: contribution.category.map { SettingEntryGroup(id: $0, title: $0) },
                detail: { makeContent() }
            )
        }
        if !entries.isEmpty { settings.addEntries(entries) }
        appliedSettingIDs = ids
    }

    private func syncDocs(slots: any SlotProviding) {
        guard regions.contains(.docs), let docs = kernel.resolveProvider((any DocsViewProviding).self)
        else { return }

        let contributions = slots.contributions(in: .docEntry)
        let ids = Set(contributions.map(\.id))
        for stale in appliedDocIDs.subtracting(ids) {
            docs.removeEntries(id: stale)
        }

        for contribution in contributions where !appliedDocIDs.contains(contribution.id) {
            guard case let .entry(title, _, makeContent, _, _) = contribution.payload else { continue }
            let entry = DocsEntry(id: contribution.id, name: title) { makeContent() }
            if contribution.category == "manual" {
                docs.addManual(entry)
            } else {
                docs.addAbout(entry)
            }
        }
        appliedDocIDs = ids
    }

    private func syncOverlays(slots: any SlotProviding) {
        guard regions.contains(.rootOverlays),
              let root = kernel.resolveProvider((any RootViewProviding).self)
        else { return }

        let contributions = slots.contributions(in: .rootOverlay)
        let ids = Set(contributions.map(\.id))
        let stale = appliedOverlayIDs.subtracting(ids)
        if !stale.isEmpty { root.removeOverlays(ids: stale) }

        let overlays = contributions.compactMap { contribution -> RootOverlayItem? in
            guard case let .wrapper(wrap) = contribution.payload else { return nil }
            return RootOverlayItem(id: contribution.id, order: contribution.order) { content in
                wrap(content)
            }
        }
        if !overlays.isEmpty { root.addOverlays(overlays) }
        appliedOverlayIDs = ids
    }

    // MARK: - 映射

    private static func toolbarPlacement(_ placement: SlotPlacement) -> ProviderToolbar.ToolbarPlacement {
        switch placement {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    #if os(iOS) || os(visionOS)
    private static func navigationBarPlacement(
        _ placement: SlotPlacement
    ) -> IOSNavigationBarPlacement {
        switch placement {
        case .leading: return .leading
        case .center: return .principal
        case .trailing: return .trailing
        }
    }
    #endif

    private static func statusBarPlacement(_ placement: SlotPlacement) -> StatusBarPlacement {
        switch placement {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    private static func toolbarCategory(_ raw: String?) -> ProviderToolbar.ToolbarItemCategory {
        guard let raw, let category = ProviderToolbar.ToolbarItemCategory(rawValue: raw) else {
            return .global
        }
        return category
    }

    private static func railCategory(_ raw: String?) -> RailViewCategory {
        guard let raw, let category = RailViewCategory(rawValue: raw) else { return .general }
        return category
    }
}
