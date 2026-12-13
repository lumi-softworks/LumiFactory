import XCTest
@testable import LumiFactoryCore

/// 状态栏弹窗菜单行的解析：默认三行、追加行、整组覆盖。
@MainActor
final class StatusBarMenuItemsTests: XCTestCase {
    #if os(macOS)
    private let identity = HostIdentity(
        appName: "Lumi",
        loggerSubsystem: "com.coffic.lumi",
        mainWindowID: "lumi.main",
        settingsWindowID: "lumi.settings",
        accessibilityPrefix: "lumi"
    )

    private func updateItem() -> HostStatusMenuItem {
        HostStatusMenuItem(
            title: "Check for Updates",
            accessibilityIdentifier: "lumi.statusbar.updates",
            action: {}
        )
    }

    /// 没声明任何菜单时就是默认三行，退出永远在最后。
    func testDefaultsKeepQuitLast() {
        let items = HostStatusBarConfiguration().resolvedMenuItems(identity: identity)

        XCTAssertEqual(
            items.map(\.accessibilityIdentifier),
            ["lumi.statusbar.main", "lumi.statusbar.settings", "lumi.statusbar.quit"]
        )
        XCTAssertEqual(items.last?.isDestructive, true)
    }

    /// 追加行插在退出之前，其余默认行与 AX 锚点不动。
    func testExtrasInsertBeforeQuit() {
        let configuration = HostStatusBarConfiguration(extraMenuItems: [updateItem()])

        let items = configuration.resolvedMenuItems(identity: identity)

        XCTAssertEqual(
            items.map(\.accessibilityIdentifier),
            [
                "lumi.statusbar.main",
                "lumi.statusbar.settings",
                "lumi.statusbar.updates",
                "lumi.statusbar.quit",
            ]
        )
    }

    /// 整组覆盖优先：宿主自己排了菜单时不再追加。
    func testExplicitMenuItemsWinOverExtras() {
        let custom = HostStatusMenuItem(title: "Only", accessibilityIdentifier: "only")
        let configuration = HostStatusBarConfiguration(
            menuItems: [custom],
            extraMenuItems: [updateItem()]
        )

        let items = configuration.resolvedMenuItems(identity: identity)

        XCTAssertEqual(items.map(\.accessibilityIdentifier), ["only"])
    }
    #endif
}
