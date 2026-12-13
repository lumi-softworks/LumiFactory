#if os(macOS)
import Foundation
import LumiFactoryCore
import LumiFactoryDesktop
import XCTest

/// 根 App 入口的交接顺序：启动器与代理谁先存在都要接上。
@MainActor
final class HostAppEntryTests: XCTestCase {
    /// `@NSApplicationDelegateAdaptor` 的实例在根 App `init()` 之后才创建，
    /// 启动器先由入口造出，代理 `init()` 必须把它认领回来。
    func testDelegateAdoptsBootstrapperCreatedBeforeIt() {
        let bootstrapper = HostAppEntry.makeBootstrapper(
            manifest: makeManifest(dataRoot: makeTemporaryDirectory())
        )
        let delegate = HostAppDelegate()
        XCTAssertTrue(delegate.bootstrapper === bootstrapper)
    }

    /// 代理先存在（`StateObject` 的 autoclosure 延后求值）时由入口直接回填。
    func testBootstrapperBackfillsExistingDelegate() {
        let delegate = HostAppDelegate()
        let bootstrapper = HostAppEntry.makeBootstrapper(
            manifest: makeManifest(dataRoot: makeTemporaryDirectory())
        )
        XCTAssertTrue(HostAppDelegate.current === delegate)
        XCTAssertTrue(delegate.bootstrapper === bootstrapper)
    }
}
#endif
