import MediaPlayer
import SwiftData
import XCTest
@testable import WhaleSong

/// 「正在播放」媒体中心与音频会话测试
@MainActor
final class NowPlayingTests: XCTestCase {

    private let suiteName = "MusicPlayerNowPlayingTests"
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private func makeTrack(
        title: String = "夜曲",
        artist: String = "周杰伦",
        album: String = "十一月的萧邦",
        composer: String = "周杰伦",
        genre: String = "流行"
    ) -> Track {
        Track(
            title: title,
            artist: artist,
            album: album,
            genre: genre,
            composer: composer,
            duration: 227,
            filePath: "/tmp/nowplaying-test.mp3"
        )
    }

    // MARK: - 元数据

    func testMetadataContainsCoreFields() {
        let track = makeTrack()
        let info = NowPlayingInfo(
            track: track,
            isPlaying: true,
            elapsed: 42,
            duration: 227,
            queueIndex: 1,
            queueCount: 12
        )
        let metadata = info.metadata

        XCTAssertEqual(metadata[MPMediaItemPropertyTitle] as? String, "夜曲")
        XCTAssertEqual(metadata[MPMediaItemPropertyArtist] as? String, "周杰伦")
        XCTAssertEqual(metadata[MPMediaItemPropertyAlbumTitle] as? String, "十一月的萧邦")
        XCTAssertEqual(metadata[MPMediaItemPropertyComposer] as? String, "周杰伦")
        XCTAssertEqual(metadata[MPMediaItemPropertyGenre] as? String, "流行")
        XCTAssertEqual(metadata[MPMediaItemPropertyPlaybackDuration] as? Double, 227)
        XCTAssertEqual(metadata[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double, 42)
        XCTAssertEqual(metadata[MPNowPlayingInfoPropertyPlaybackRate] as? Double, 1.0)
        XCTAssertEqual(metadata[MPNowPlayingInfoPropertyPlaybackQueueIndex] as? Int, 1)
        XCTAssertEqual(metadata[MPNowPlayingInfoPropertyPlaybackQueueCount] as? Int, 12)
        XCTAssertEqual(metadata[MPNowPlayingInfoPropertyIsLiveStream] as? Bool, false)
        XCTAssertEqual(metadata[MPNowPlayingInfoPropertyExternalContentIdentifier] as? String, track.uid.uuidString)
    }

    func testPausedRateIsZero() {
        let info = NowPlayingInfo(track: makeTrack(), isPlaying: false, elapsed: 0, duration: 100, queueIndex: 0, queueCount: 1)
        XCTAssertEqual(info.metadata[MPNowPlayingInfoPropertyPlaybackRate] as? Double, 0.0)
        XCTAssertEqual(info.metadata[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double, 0)
    }

    func testEmptyOptionalFieldsAreOmitted() {
        let track = makeTrack(artist: "", album: "", composer: "", genre: "")
        let metadata = NowPlayingInfo(track: track, isPlaying: true, elapsed: 0, duration: 60, queueIndex: 0, queueCount: 1).metadata
        // 空字段用 displayXXX 兜底文案，而不是从字典里消失；文案本身随语言变化，这里只验证接线
        XCTAssertEqual(metadata[MPMediaItemPropertyAlbumTitle] as? String, track.displayAlbum)
        XCTAssertEqual(metadata[MPMediaItemPropertyArtist] as? String, track.displayArtist)
        XCTAssertNil(metadata[MPMediaItemPropertyComposer])
        XCTAssertNil(metadata[MPMediaItemPropertyGenre])
        XCTAssertEqual(metadata[MPMediaItemPropertyTitle] as? String, "夜曲")
    }

    func testDurationFallsBackToTrackDuration() {
        let track = makeTrack()
        let info = NowPlayingInfo(track: track, isPlaying: true, elapsed: -5, duration: 0, queueIndex: 0, queueCount: 1)
        XCTAssertEqual(info.duration, track.duration)
        XCTAssertEqual(info.elapsed, 0, "负进度应夹到 0")
    }

    // MARK: - 打断判定

    func testInterruptionDecision() {
        XCTAssertTrue(AudioSessionController.shouldInterrupt(isPlaying: true, otherAudioActive: true, autoPause: true))
        XCTAssertFalse(AudioSessionController.shouldInterrupt(isPlaying: false, otherAudioActive: true, autoPause: true))
        XCTAssertFalse(AudioSessionController.shouldInterrupt(isPlaying: true, otherAudioActive: false, autoPause: true))
        XCTAssertFalse(AudioSessionController.shouldInterrupt(isPlaying: true, otherAudioActive: true, autoPause: false))
    }

    func testResumeDecision() {
        XCTAssertTrue(AudioSessionController.shouldResume(
            wasPlayingBeforeInterruption: true, otherAudioActive: false, autoResume: true, isPlaying: false
        ))
        XCTAssertFalse(AudioSessionController.shouldResume(
            wasPlayingBeforeInterruption: true, otherAudioActive: true, autoResume: true, isPlaying: false
        ))
        XCTAssertFalse(AudioSessionController.shouldResume(
            wasPlayingBeforeInterruption: true, otherAudioActive: false, autoResume: false, isPlaying: false
        ))
        XCTAssertFalse(AudioSessionController.shouldResume(
            wasPlayingBeforeInterruption: true, otherAudioActive: false, autoResume: true, isPlaying: true
        ))
    }

    // MARK: - 系统查询

    func testOutputDeviceQuery() throws {
        guard let device = AudioSessionController.currentOutputDevice() else {
            throw XCTSkip("本机没有默认输出设备")
        }
        XCTAssertFalse(device.name.isEmpty, "应能读到输出设备名称")
        XCTAssertGreaterThan(device.sampleRate, 0, "应能读到采样率")
        XCTAssertGreaterThanOrEqual(device.channels, 0)
    }

    func testHeadphoneLossPauseRule() {
        XCTAssertTrue(AudioSessionController.shouldPauseOnHeadphoneLoss(
            wasPrivate: true, isPrivate: false, oldDeviceStillExists: true, sameDevice: true
        ), "3.5mm 拔耳机：同一内置设备切换 data source 应暂停")
        XCTAssertTrue(AudioSessionController.shouldPauseOnHeadphoneLoss(
            wasPrivate: true, isPrivate: false, oldDeviceStillExists: false, sameDevice: false
        ), "蓝牙耳机断开、旧设备消失应暂停")
        XCTAssertFalse(AudioSessionController.shouldPauseOnHeadphoneLoss(
            wasPrivate: true, isPrivate: true, oldDeviceStillExists: true, sameDevice: false
        ), "换成另一副耳机不应暂停")
        XCTAssertFalse(AudioSessionController.shouldPauseOnHeadphoneLoss(
            wasPrivate: true, isPrivate: false, oldDeviceStillExists: true, sameDevice: false
        ), "手动切到其他设备、旧设备仍在时不应暂停")
    }

    func testBluetoothMACParsing() {
        XCTAssertEqual(
            AudioSessionController.bluetoothMAC(fromUID: "00-11-22-33-44-55:46"),
            "00-11-22-33-44-55"
        )
        XCTAssertNil(AudioSessionController.bluetoothMAC(fromUID: "not-a-mac"))
    }

    func testOtherAudioActivityQuery() {
        // 只验证查询路径可用且不崩溃
        let active = AudioSessionController.isOtherAudioActive(excludingPID: getpid())
        XCTAssertEqual(active, active)
    }

    // MARK: - 媒体中心发布

    func testNowPlayingPublishAndDisable() throws {
        let schema = Schema([Track.self, Playlist.self, LibraryFolder.self])
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true, allowsSave: true)]
        )
        let context = container.mainContext
        let dir = try TestAudioFiles.makeTempDir()
        let url = dir.appendingPathComponent("nowplaying.wav")
        try TestAudioFiles.writeWAV(to: url, seconds: 3, sampleRate: 44100, channels: 1)
        let track = Track(title: "夜曲", artist: "周杰伦", album: "十一月的萧邦", duration: 3, filePath: url.path)
        context.insert(track)

        let player = PlayerController(context: context, defaults: defaults)
        let controller = NowPlayingController(player: player, context: context, defaults: defaults, publishDelay: .zero)
        let center = MPNowPlayingInfoCenter.default()

        player.play(list: [track], startAt: 0)
        XCTAssertEqual(center.nowPlayingInfo?[MPMediaItemPropertyTitle] as? String, "夜曲")
        XCTAssertEqual(center.playbackState, .playing)
        XCTAssertEqual(controller.publishedTitle, "夜曲")

        player.togglePlay()
        XCTAssertEqual(center.nowPlayingInfo?[MPNowPlayingInfoPropertyPlaybackRate] as? Double, 0.0)
        XCTAssertEqual(center.playbackState, .paused)

        controller.setEnabled(false)
        XCTAssertNil(center.nowPlayingInfo)
        XCTAssertFalse(controller.isEnabled)

        controller.setEnabled(true)
        XCTAssertEqual(center.nowPlayingInfo?[MPMediaItemPropertyTitle] as? String, "夜曲")
        XCTAssertTrue(defaults.bool(forKey: "nowPlaying.enabled"))
    }
}
