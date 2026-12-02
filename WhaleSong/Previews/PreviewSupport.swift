import SwiftData
import SwiftUI

/// 预览用的内存资料库：每次建一个临时容器，不碰真实数据
@MainActor
enum PreviewData {
    static func makeContainer() -> ModelContainer {
        let schema = Schema([Track.self, Playlist.self, LibraryFolder.self])
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true, allowsSave: true)
        let container = try! ModelContainer(for: schema, configurations: [configuration])
        seed(container.mainContext)
        return container
    }

    /// 预览用的一张示例封面（渐变 + 音符）
    static func sampleArtwork() -> Data? {
        let side = 128.0
        let image = NSImage(size: NSSize(width: side, height: side))
        image.lockFocus()
        NSColor.systemIndigo.setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: side, height: side)).fill()
        let symbol = NSImage.SymbolConfiguration(pointSize: 56, weight: .medium)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
        if let note = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)?
            .withSymbolConfiguration(symbol) {
            let size = note.size
            note.draw(in: NSRect(x: (side - size.width) / 2, y: (side - size.height) / 2,
                                width: size.width, height: size.height))
        }
        image.unlockFocus()
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    static func sampleTrack(title: String = "夜曲", isMissing: Bool = false, withArtwork: Bool = false) -> Track {
        Track(
            title: title,
            artist: "周杰伦",
            album: "十一月的萧邦",
            genre: "流行",
            composer: "周杰伦",
            year: 2005,
            trackNumber: 3,
            duration: 227,
            fileFormat: "mp3",
            sampleRate: 44100,
            channels: 2,
            bitrate: 320,
            filePath: "/Users/preview/Music/\(title).mp3",
            isFavorite: true,
            isMissing: isMissing,
            artworkData: withArtwork ? sampleArtwork() : nil
        )
    }

    private static func seed(_ context: ModelContext) {
        let folder = LibraryFolder(path: "/Users/preview/Music", name: "音乐")
        context.insert(folder)

        let samples: [(title: String, artist: String, album: String, duration: Double, format: String)] = [
            ("夜曲", "周杰伦", "十一月的萧邦", 227, "mp3"),
            ("晴天", "周杰伦", "叶惠美", 269, "mp3"),
            ("Lemon", "米津玄師", "BOOTLEG", 256, "flac"),
            ("Bohemian Rhapsody", "Queen", "A Night at the Opera", 355, "m4a"),
            ("起风了", "买辣椒也用券", "起风了", 325, "mp3"),
            ("Blue in Green", "Miles Davis", "Kind of Blue", 337, "wav")
        ]

        var tracks: [Track] = []
        for (index, sample) in samples.enumerated() {
            let track = Track(
                title: sample.title,
                artist: sample.artist,
                album: sample.album,
                genre: index.isMultiple(of: 2) ? "流行" : "爵士",
                duration: sample.duration,
                fileSize: 8_400_000 + index * 512_000,
                fileFormat: sample.format,
                sampleRate: 44100,
                channels: 2,
                bitrate: 320,
                filePath: "/Users/preview/Music/\(sample.title).\(sample.format)",
                isFavorite: index.isMultiple(of: 3),
                playCount: index * 4,
                lastPlayedAt: index.isMultiple(of: 2) ? .now.addingTimeInterval(-3600) : nil
            )
            track.folder = folder
            context.insert(track)
            tracks.append(track)
        }

        let playlist = Playlist(name: "深夜循环", accentIndex: 1)
        context.insert(playlist)
        tracks.prefix(4).forEach { playlist.append($0) }

        let commute = Playlist(name: "通勤", accentIndex: 4)
        context.insert(commute)
        tracks.suffix(3).forEach { commute.append($0) }

        try? context.save()
    }
}

/// 预览用的依赖：播放器、导入器、媒体中心、音频会话
@MainActor
struct PreviewDependencies {
    let container: ModelContainer
    let player: PlayerController
    let importer: LibraryImporter
    let nowPlaying: NowPlayingController
    let session: AudioSessionController

    static func make(currentTrack: Bool = false) -> PreviewDependencies {
        let container = PreviewData.makeContainer()
        let context = container.mainContext
        let defaults = previewDefaults()
        let player = PlayerController(context: context, defaults: defaults)
        let importer = LibraryImporter(context: context)
        let nowPlaying = NowPlayingController(player: player, context: context, defaults: defaults)
        let session = AudioSessionController(player: player, defaults: defaults)
        // 预览时不要因为系统里其他 App 在放音频而自动暂停
        session.autoPauseOnInterruption = false
        session.autoResumeAfterInterruption = false

        if currentTrack {
            let tracks = (try? context.fetch(FetchDescriptor<Track>(sortBy: [SortDescriptor(\.title)]))) ?? []
            player.queue = tracks
            player.queueIndex = 0
            player.currentTrack = tracks.first
            player.duration = tracks.first?.duration ?? 0
            player.currentTime = 83
            player.isPlaying = true
        }
        return PreviewDependencies(
            container: container,
            player: player,
            importer: importer,
            nowPlaying: nowPlaying,
            session: session
        )
    }

    /// 预览不读也不写真实偏好
    private static func previewDefaults() -> UserDefaults {
        let suite = "WhaleSongPreviewDefaults"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }
}

/// 给预览注入内存数据与依赖
private struct PreviewEnvironment: ViewModifier {
    let dependencies: PreviewDependencies

    func body(content: Content) -> some View {
        content
            .modelContainer(dependencies.container)
            .environment(dependencies.player)
            .environment(dependencies.importer)
            .environment(dependencies.nowPlaying)
            .environment(dependencies.session)
            .environment(FileInfoSelection())
    }
}

extension View {
    /// 预览专用：注入内存资料库与全部环境对象
    func previewEnvironment(currentTrack: Bool = false) -> some View {
        modifier(PreviewEnvironment(dependencies: .make(currentTrack: currentTrack)))
    }
}
