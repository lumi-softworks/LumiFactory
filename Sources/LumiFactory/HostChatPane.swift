import KernelCore
import ProviderChatSection
import ProviderConversation
import ProviderRootView
import SwiftUI

/// 绑定到 `ChatSectionProviding` 的根视图尾部面板。
///
/// 分栏显隐与宽度跟随聊天区 Provider：Provider 是唯一状态源，面板只负责把
/// 状态搬进 `RootViewPane`（根视图按 pane 的可见性与宽度渲染）。
@MainActor
public final class HostChatPane: RootViewPane {
    private var visibilityObserver: (any ChatSectionProvidingObserverHandle)?
    private var widthObserver: (any ChatSectionProvidingObserverHandle)?
    private let widthResizeHandler: @MainActor (CGFloat) -> Void

    public init(id: String, chat: any ChatSectionProviding) {
        let width = chat.chatSectionWidth
        widthResizeHandler = chat.saveCurrentWidth
        super.init(
            id: id,
            minWidth: width.minWidth,
            idealWidth: width.idealWidth,
            maxWidth: width.maxWidth,
            isVisible: chat.isVisible,
            content: chat.makeChatSectionView()
        )
        visibilityObserver = chat.addObserver { [weak self] event in
            guard case let .visibilityChanged(isVisible) = event else { return }
            self?.isVisible = isVisible
        }
        widthObserver = chat.addObserver { [weak self] event in
            guard case let .widthChanged(width) = event else { return }
            self?.updateDimensions(
                minWidth: width.minWidth,
                idealWidth: width.idealWidth,
                maxWidth: width.maxWidth
            )
        }
    }

    public override func saveWidth(_ width: CGFloat) {
        widthResizeHandler(width)
    }
}

/// 聊天分栏接线（装配期调用一次）。
@MainActor
public enum HostChatPaneWiring {
    /// 把聊天区挂成根视图的尾部面板。
    ///
    /// 必须在插件全部启动后调用：会话管理可能已被插件替换（order 更低者先启动），
    /// 提前绑定会绑到被替换掉的内存实现。
    public static func wire(kernel: KernelCoreContainer, id: String) {
        guard let rootView = kernel.resolveProvider((any RootViewProviding).self),
              let chat = kernel.resolveProvider((any ChatSectionProviding).self) else {
            return
        }
        if let conversations = kernel.resolveProvider((any ConversationManaging).self) {
            chat.bindConversationSelection(conversations)
        }
        rootView.setTrailingPane(HostChatPane(id: id, chat: chat))
    }
}

/// 聊天区显隐代理：宿主把「工作台激活 / 退出」翻译成聊天分栏的收起 / 恢复。
///
/// 插件包（如 Booklet Maker）不该依赖 `ProviderChatSection`，由宿主注入
/// `onWorkspaceActivate` / `onWorkspaceDeactivate` 闭包；本类型负责把闭包接到
/// 聊天区 Provider 上。Provider 在 `registerProviders` 阶段才就位，早于插件启动，
/// 所以宿主在 `PluginFactory.didRegisterProviders(in:)` 里 `attach(kernel:)`；
/// 容器为 nil 时闭包退化为空操作。
@MainActor
public final class HostChatVisibilityProxy {
    private weak var kernel: KernelCoreContainer?

    public init() {}

    public func attach(kernel: KernelCoreContainer) {
        self.kernel = kernel
    }

    /// 工作台激活：收起聊天区。
    public func activate() {
        kernel?.resolveProvider((any ChatSectionProviding).self)?.setVisible(false)
    }

    /// 工作台退出：恢复聊天区。
    public func deactivate() {
        kernel?.resolveProvider((any ChatSectionProviding).self)?.setVisible(true)
    }
}
