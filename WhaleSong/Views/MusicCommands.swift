import SwiftUI

struct MusicCommands: Commands {
    let player: PlayerController
    let importer: LibraryImporter

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("导入音乐文件夹…") {
                importer.presentOpenPanel()
            }
        }
        CommandGroup(after: .systemServices) {
            Button("播放 / 暂停") { player.togglePlay() }
            Button("下一首") { player.playNext() }
            Button("上一首") { player.playPrevious() }
            Button("随机播放开关") { player.toggleShuffle() }
            Button("切换循环模式") { player.cycleRepeat() }
            Button("显示 / 隐藏播放列表") {
                NotificationCenter.default.post(name: .toggleQueueSidebar, object: nil)
            }
        }
    }
}
