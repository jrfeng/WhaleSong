import AppKit
import SwiftData
import SwiftUI

@main
struct WhaleSongApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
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
        let controller = PlayerController(context: context)
        controller.restoreLastSession()
        let nowPlayingController = NowPlayingController(player: controller, context: context)
        let sessionController = AudioSessionController(player: controller)

        player = controller
        AppDelegate.player = controller
        importer = libraryImporter
        nowPlaying = nowPlayingController
        audioSession = sessionController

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


/// Dock 图标右键菜单；每次打开时按当前播放状态重建。
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static weak var player: PlayerController?

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        guard let player = Self.player else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false

        let toggle = NSMenuItem(
            title: player.isPlaying ? String(localized: "暂停") : String(localized: "播放"),
            action: #selector(togglePlay),
            keyEquivalent: ""
        )
        toggle.target = self
        menu.addItem(toggle)

        let favorite = NSMenuItem(
            title: player.currentTrack?.isFavorite == true
                ? String(localized: "取消收藏")
                : String(localized: "收藏"),
            action: #selector(toggleFavorite),
            keyEquivalent: ""
        )
        favorite.target = self
        favorite.isEnabled = player.currentTrack != nil
        menu.addItem(favorite)

        menu.addItem(.separator())

        let previous = NSMenuItem(
            title: String(localized: "上一曲"),
            action: #selector(playPrevious),
            keyEquivalent: ""
        )
        previous.target = self
        menu.addItem(previous)

        let next = NSMenuItem(
            title: String(localized: "下一曲"),
            action: #selector(playNext),
            keyEquivalent: ""
        )
        next.target = self
        menu.addItem(next)

        menu.addItem(.separator())

        let shuffle = NSMenuItem(
            title: String(localized: "随机播放"),
            action: nil,
            keyEquivalent: ""
        )
        let shuffleMenu = NSMenu()
        shuffleMenu.autoenablesItems = false
        let shuffleOn = NSMenuItem(
            title: String(localized: "随机播放"),
            action: #selector(setShuffledOn),
            keyEquivalent: ""
        )
        shuffleOn.target = self
        shuffleOn.state = player.isShuffled ? .on : .off
        shuffleMenu.addItem(shuffleOn)
        let shuffleOff = NSMenuItem(
            title: String(localized: "顺序播放"),
            action: #selector(setShuffledOff),
            keyEquivalent: ""
        )
        shuffleOff.target = self
        shuffleOff.state = player.isShuffled ? .off : .on
        shuffleMenu.addItem(shuffleOff)
        shuffle.submenu = shuffleMenu
        menu.addItem(shuffle)

        let repeatItem = NSMenuItem(
            title: String(localized: "循环模式"),
            action: nil,
            keyEquivalent: ""
        )
        let repeatMenu = NSMenu()
        repeatMenu.autoenablesItems = false
        for mode in RepeatMode.allCases {
            let item = NSMenuItem(
                title: mode.label,
                action: #selector(setRepeatMode(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = mode.rawValue
            item.state = player.repeatMode == mode ? .on : .off
            repeatMenu.addItem(item)
        }
        repeatItem.submenu = repeatMenu
        menu.addItem(repeatItem)

        return menu
    }

    @objc private func togglePlay() {
        Self.player?.togglePlay()
    }

    @objc private func toggleFavorite() {
        Self.player?.toggleFavorite()
    }

    @objc private func playPrevious() {
        Self.player?.playPrevious()
    }

    @objc private func playNext() {
        Self.player?.playNext()
    }

    @objc private func setShuffledOn() {
        Self.player?.setShuffled(true)
    }

    @objc private func setShuffledOff() {
        Self.player?.setShuffled(false)
    }

    @objc private func setRepeatMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let mode = RepeatMode(rawValue: raw) else { return }
        Self.player?.setRepeat(mode)
    }
}
