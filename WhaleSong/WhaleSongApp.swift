import AppKit
import SwiftData
import SwiftUI

@main
struct WhaleSongApp: App {
    private let container: ModelContainer
    @State private var player: PlayerController
    @State private var importer: LibraryImporter
    @State private var nowPlaying: NowPlayingController
    @State private var audioSession: AudioSessionController
    @State private var fileInfoSelection = FileInfoSelection()

    init() {
        let schema = Schema([Track.self, Playlist.self, LibraryFolder.self])
        let configuration = StoreLocation.configuration(schema: schema)
        do {
            container = try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            // 极端情况下（旧数据库不兼容等）退回内存存储，保证应用可启动
            container = try! ModelContainer(
                for: schema,
                configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
            )
        }

        let context = container.mainContext
        // 先完成卷路径重映射，再恢复播放会话；否则外置盘/网络卷刚挂载时
        // 仍会用旧路径判断当前曲目，导致当前曲目丢失。
        let libraryImporter = LibraryImporter(context: context)
        libraryImporter.refreshMissingStatus()
        let controller = PlayerController(context: context)
        controller.restoreLastSession()
        let nowPlayingController = NowPlayingController(player: controller, context: context)
        let sessionController = AudioSessionController(player: controller)

        player = controller
        importer = libraryImporter
        nowPlaying = nowPlayingController
        audioSession = sessionController

        Task { await libraryImporter.backfillArtworkFromFileIcons() }
    }

    var body: some Scene {
        Window("Whale Song", id: "main") {
            ContentView()
                .modelContainer(container)
                .environment(player)
                .environment(importer)
                .environment(nowPlaying)
                .environment(audioSession)
                .environment(fileInfoSelection)
        }
        .defaultSize(width: 1000, height: 640)
        .commands {
            MusicCommands(player: player, importer: importer)
        }

        Window("文件信息", id: "fileInfo") {
            FileInfoWindow()
                .modelContainer(container)
                .environment(fileInfoSelection)
        }
        .windowResizability(.contentSize)
        .defaultSize(width: 520, height: 560)

        Settings {
            SettingsView()
                .modelContainer(container)
                .environment(player)
                .environment(importer)
                .environment(nowPlaying)
                .environment(audioSession)
        }
    }
}
