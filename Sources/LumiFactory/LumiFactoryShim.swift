// 兼容门面：既有宿主继续 `import LumiFactory`，符号经 `@_exported` 转出。
//
// 拆分后的三个 target：
// - `LumiFactoryCore`：跨平台装配流水线与共享视图；
// - `LumiFactoryDesktop`：macOS 应用生命周期 / 场景 / 命令 / 设置窗口 / 状态栏；
// - `LumiFactoryMobile`：iOS / visionOS 的 Tab 壳。
//
// 只面向单一平台的宿主应直接依赖 `LumiFactoryCore` + 对应平台 target，
// 移动端由此不再编译桌面壳。
@_exported import LumiFactoryCore
#if os(macOS)
@_exported import LumiFactoryDesktop
#else
@_exported import LumiFactoryMobile
#endif
