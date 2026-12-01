/// 主窗口的「重新打开」入口：保存 `openWindow(id:)` 动作，供 AppDelegate 在 Dock 图标重开时调用。
@MainActor
final class WindowOpener {
    static let shared = WindowOpener()

    /// 由 ContentView 在出现时写入
    var openMainWindow: (() -> Void)?
}
