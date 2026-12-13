import Foundation

/// 本包共享资源（`Localizable.xcstrings`）的入口。
///
/// 资源只随核心 target 打包；平台壳 target 不带资源，文案统一从这里取，
/// 避免同一份字符串表在多个 target 里各存一份。
public enum HostResources {
    public static var bundle: Bundle { .module }
}
