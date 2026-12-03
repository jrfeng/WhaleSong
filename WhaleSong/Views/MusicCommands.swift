import SwiftUI

extension Notification.Name {
    static let newPlaylistRequested = Notification.Name("WhaleSong.newPlaylistRequested")
    static let importPlaylistRequested = Notification.Name("WhaleSong.importPlaylistRequested")
}

struct MusicCommands: Commands {
    let player: PlayerController
    let importer: LibraryImporter

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("新建歌单") {
                NotificationCenter.default.post(name: .newPlaylistRequested, object: nil)
            }
            Button("导入歌单") {
                NotificationCenter.default.post(name: .importPlaylistRequested, object: nil)
            }
            Button("添加音乐文件夹") {
                importer.presentOpenPanel()
            }
        }
        CommandGroup(after: .systemServices) {
            Button("播放 / 暂停") { player.togglePlay() }
            Button("下一首") { player.playNext() }
            Button("上一首") { player.playPrevious() }
            Button("随机播放开关") { player.toggleShuffle() }
            Button("切换循环模式") { player.cycleRepeat() }
        }
    }
}
