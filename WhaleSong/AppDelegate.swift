import AppKit

/// AppKit 层代理：处理「点 Dock 图标 / 重新打开」时没有窗口的情况。
/// SwiftUI 在窗口被关闭后不会自动重建，于是这里显式恢复隐藏窗口，或重新打开主窗口。
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// 访达双击音频文件 / 拖到 Dock 图标时触发
    func application(_ application: NSApplication, open urls: [URL]) {
        OpenFileCoordinator.shared.enqueue(urls)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !flag else {
            sender.activate(ignoringOtherApps: true)
            return true
        }

        // 1. 主窗口还在，只是被隐藏/最小化（⌘H、Dock 最小化）
        if let window = sender.windows.first(where: { isMainWindow($0) }) {
            sender.unhide(nil)
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
            sender.activate(ignoringOtherApps: true)
            return true
        }

        // 2. 窗口已被关闭销毁：等 SwiftUI 处理完这次 reopen 事件，仍然没有窗口就重新打开
        DispatchQueue.main.async {
            Task { @MainActor in
                guard !NSApp.windows.contains(where: { $0.isVisible }) else { return }
                WindowOpener.shared.openMainWindow?()
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        return true
    }

    /// 主窗口的 identifier 形如 main-AppWindow-1；设置窗口等不算
    private func isMainWindow(_ window: NSWindow) -> Bool {
        window.identifier?.rawValue.contains("main-AppWindow") == true || window.title == "Whale Song"
    }

}
