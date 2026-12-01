import AppKit
import Foundation

extension Notification.Name {
    /// 有音频文件从访达（或其他 App）交给本 App 打开
    static let openAudioFiles = Notification.Name("WhaleSong.openAudioFiles")
}

/// 接收访达双击 / 拖到 Dock 图标等「用本 App 打开文件」的事件，
/// 先缓存起来，等主界面出现后再交给导入器与播放器处理。
@MainActor
final class OpenFileCoordinator {
    static let shared = OpenFileCoordinator()

    private var pending: [URL] = []

    func enqueue(_ urls: [URL]) {
        let files = urls.filter { $0.isFileURL }
        guard !files.isEmpty else { return }
        pending.append(contentsOf: files)
        NotificationCenter.default.post(name: .openAudioFiles, object: nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func take() -> [URL] {
        defer { pending.removeAll() }
        return pending
    }
}
