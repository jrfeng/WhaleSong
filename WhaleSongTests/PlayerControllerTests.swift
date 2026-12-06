import XCTest
import SwiftData
@testable import WhaleSong

/// 播放控制器测试：队列、上下曲、循环、随机、会话恢复
@MainActor
final class PlayerControllerTests: XCTestCase {

    private let suiteName = "MusicPlayerPlayerTests"
    private var defaults: UserDefaults!
    private var container: ModelContainer!
    private var context: ModelContext!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
        let schema = Schema([Track.self, Playlist.self, LibraryFolder.self])
        let config = ModelConfiguration(isStoredInMemoryOnly: true, allowsSave: true)
        container = try! ModelContainer(for: schema, configurations: [config])
        context = container.mainContext
    }

    private func makeTrack(name: String, seconds: Double) throws -> Track {
        let dir = try TestAudioFiles.makeTempDir()
        let url = dir.appendingPathComponent(name)
        try TestAudioFiles.writeWAV(to: url, seconds: seconds, sampleRate: 44100, channels: 1)
        let track = Track(title: name, duration: seconds, filePath: url.path)
        context.insert(track)
        return track
    }

    /// 轮询等待条件成立（AVPlayer 的时长与进度回调是异步的）
    private func waitUntil(_ condition: () -> Bool, timeout: Double = 4.0) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 40_000_000)
        }
        return condition()
    }

    func testPlayStartsFirstTrackAndCounts() async throws {
        let t1 = try makeTrack(name: "one.wav", seconds: 2)
        let t2 = try makeTrack(name: "two.wav", seconds: 1)
        let player = PlayerController(context: context, defaults: defaults)

        player.play(list: [t1, t2], startAt: 0)
        XCTAssertTrue(player.isPlaying)
        XCTAssertEqual(player.currentTrack?.uid, t1.uid)
        XCTAssertEqual(player.queue.count, 2)
        XCTAssertEqual(t1.playCount, 1)
        XCTAssertNotNil(t1.lastPlayedAt)

        let loaded = await waitUntil { player.duration > 1.9 }
        XCTAssertTrue(loaded, "应加载精确时长，实际为 \(player.duration)")
    }

    func testDropTracksRemovesThemFromQueueKeepingCurrent() throws {
        let t1 = try makeTrack(name: "a.wav", seconds: 1)
        let t2 = try makeTrack(name: "b.wav", seconds: 1)
        let t3 = try makeTrack(name: "c.wav", seconds: 1)
        let player = PlayerController(context: context, defaults: defaults)
        player.play(list: [t1, t2, t3], startAt: 0)

        player.dropTracks(withIDs: [t2.uid])

        XCTAssertEqual(player.queue.map(\.uid), [t1.uid, t3.uid])
        XCTAssertEqual(player.currentTrack?.uid, t1.uid, "删掉别的曲目不应打断当前播放")
    }

    func testDropTracksStopsWhenCurrentIsRemoved() throws {
        let t1 = try makeTrack(name: "a.wav", seconds: 1)
        let t2 = try makeTrack(name: "b.wav", seconds: 1)
        let player = PlayerController(context: context, defaults: defaults)
        player.play(list: [t1, t2], startAt: 0)
        XCTAssertTrue(player.isPlaying)

        player.dropTracks(withIDs: [t1.uid])

        XCTAssertNil(player.currentTrack, "当前曲目被删后应清空")
        XCTAssertFalse(player.isPlaying, "应停止播放")
        XCTAssertEqual(player.duration, 0)
        XCTAssertEqual(player.queue.map(\.uid), [t2.uid], "队列里其他曲目保留")
    }

    func testPlayNextAdvancesAndWraps() throws {
        let t1 = try makeTrack(name: "one.wav", seconds: 1)
        let t2 = try makeTrack(name: "two.wav", seconds: 1)
        let player = PlayerController(context: context, defaults: defaults)
        player.setRepeat(.all)

        player.play(list: [t1, t2], startAt: 0)
        player.playNext()
        XCTAssertEqual(player.currentTrack?.uid, t2.uid)

        player.playNext()
        XCTAssertEqual(player.currentTrack?.uid, t1.uid, "列表循环应回到第一首")
    }

    func testMoveQueueItemsKeepsCurrentTrackAndPlayOrder() throws {
        let t1 = try makeTrack(name: "a.wav", seconds: 1)
        let t2 = try makeTrack(name: "b.wav", seconds: 1)
        let t3 = try makeTrack(name: "c.wav", seconds: 1)
        let player = PlayerController(context: context, defaults: defaults)

        player.play(list: [t1, t2, t3], startAt: 1)
        XCTAssertEqual(player.currentTrack?.uid, t2.uid)

        player.moveQueueItems(from: IndexSet(integer: 0), to: 3)

        XCTAssertEqual(player.queue.map(\.uid), [t2.uid, t3.uid, t1.uid])
        XCTAssertEqual(player.currentTrack?.uid, t2.uid, "当前曲目不应被改变")
        XCTAssertEqual(player.queueIndex, 0, "queueIndex 应跟随当前曲目")

        player.playNext()
        XCTAssertEqual(player.currentTrack?.uid, t3.uid, "拖拽后下一首仍应是原来的下一首")
    }

    func testMoveQueueItemsRecomputesNextTrackFromNewOrder() throws {
        let a = try makeTrack(name: "a.wav", seconds: 1)
        let b = try makeTrack(name: "b.wav", seconds: 1)
        let c = try makeTrack(name: "c.wav", seconds: 1)
        let d = try makeTrack(name: "d.wav", seconds: 1)
        let player = PlayerController(context: context, defaults: defaults)

        player.play(list: [a, b, c, d], startAt: 1)
        XCTAssertEqual(player.currentTrack?.uid, b.uid)

        // 把原来的“下一首” c 拖到最前面：新顺序 c, a, b, d
        player.moveQueueItems(from: IndexSet(integer: 2), to: 0)

        XCTAssertEqual(player.queue.map(\.uid), [c.uid, a.uid, b.uid, d.uid])
        XCTAssertEqual(player.currentTrack?.uid, b.uid)
        XCTAssertEqual(player.queueIndex, 2, "当前曲目索引应指向新位置")

        player.playNext()
        XCTAssertEqual(player.currentTrack?.uid, d.uid, "下一首应按拖拽后的新顺序")
    }

    func testMoveQueueItemsBeforeCurrentShiftsIndexDown() throws {
        let a = try makeTrack(name: "a.wav", seconds: 1)
        let b = try makeTrack(name: "b.wav", seconds: 1)
        let c = try makeTrack(name: "c.wav", seconds: 1)
        let d = try makeTrack(name: "d.wav", seconds: 1)
        let player = PlayerController(context: context, defaults: defaults)
        player.play(list: [a, b, c, d], startAt: 2)
        XCTAssertEqual(player.currentTrack?.uid, c.uid)

        // 把当前曲目之前的 a 拖到队尾：c 应前移到下标 1
        player.moveQueueItems(from: IndexSet(integer: 0), to: 4)

        XCTAssertEqual(player.queue.map(\.uid), [b.uid, c.uid, d.uid, a.uid])
        XCTAssertEqual(player.currentTrack?.uid, c.uid)
        XCTAssertEqual(player.queueIndex, 1)

        player.playNext()
        XCTAssertEqual(player.currentTrack?.uid, d.uid)
    }

    func testMoveQueueItemsAfterCurrentShiftsIndexUp() throws {
        let a = try makeTrack(name: "a.wav", seconds: 1)
        let b = try makeTrack(name: "b.wav", seconds: 1)
        let c = try makeTrack(name: "c.wav", seconds: 1)
        let d = try makeTrack(name: "d.wav", seconds: 1)
        let player = PlayerController(context: context, defaults: defaults)
        player.play(list: [a, b, c, d], startAt: 1)
        XCTAssertEqual(player.currentTrack?.uid, b.uid)

        // 把当前曲目之后的 d 拖到最前：b 应后移到下标 2
        player.moveQueueItems(from: IndexSet(integer: 3), to: 0)

        XCTAssertEqual(player.queue.map(\.uid), [d.uid, a.uid, b.uid, c.uid])
        XCTAssertEqual(player.currentTrack?.uid, b.uid)
        XCTAssertEqual(player.queueIndex, 2)

        player.playNext()
        XCTAssertEqual(player.currentTrack?.uid, c.uid)
    }

    func testMoveQueueItemsDragsCurrentItself() throws {
        let a = try makeTrack(name: "a.wav", seconds: 1)
        let b = try makeTrack(name: "b.wav", seconds: 1)
        let c = try makeTrack(name: "c.wav", seconds: 1)
        let d = try makeTrack(name: "d.wav", seconds: 1)
        let player = PlayerController(context: context, defaults: defaults)
        player.setRepeat(.all)
        player.play(list: [a, b, c, d], startAt: 1)

        // 把当前曲目 b 拖到队尾
        player.moveQueueItems(from: IndexSet(integer: 1), to: 4)

        XCTAssertEqual(player.queue.map(\.uid), [a.uid, c.uid, d.uid, b.uid])
        XCTAssertEqual(player.currentTrack?.uid, b.uid)
        XCTAssertEqual(player.queueIndex, 3)

        player.playNext()
        XCTAssertEqual(player.currentTrack?.uid, a.uid, "列表循环下应回到第一首")
    }

    func testMoveQueueItemsWorksWhileShuffled() throws {
        let a = try makeTrack(name: "a.wav", seconds: 1)
        let b = try makeTrack(name: "b.wav", seconds: 1)
        let c = try makeTrack(name: "c.wav", seconds: 1)
        let d = try makeTrack(name: "d.wav", seconds: 1)
        let player = PlayerController(context: context, defaults: defaults)

        player.play(list: [a, b, c, d], startAt: 0)
        player.toggleShuffle()
        XCTAssertTrue(player.isShuffled)

        // 随机模式下把 c 拖到最前：队列顺序应改变，当前曲目 a 的下标跟着挪到 1
        player.moveQueueItems(from: IndexSet(integer: 2), to: 0)

        XCTAssertEqual(player.queue.map(\.uid), [c.uid, a.uid, b.uid, d.uid])
        XCTAssertEqual(player.currentTrack?.uid, a.uid)
        XCTAssertEqual(player.queueIndex, 1, "当前曲目下标应跟随条目移动")
    }

    func testRepeatOneStillAdvancesOnManualNext() async throws {
        let t1 = try makeTrack(name: "one.wav", seconds: 2)
        let t2 = try makeTrack(name: "two.wav", seconds: 1)
        let player = PlayerController(context: context, defaults: defaults)
        player.setRepeat(.one)

        player.play(list: [t1, t2], startAt: 0)
        player.seek(1.0)
        let seeked = await waitUntil { abs(player.currentTime - 1.0) < 0.2 }
        XCTAssertTrue(seeked, "进度应到达 1 秒，实际为 \(player.currentTime)")

        player.playNext()
        XCTAssertEqual(player.currentTrack?.uid, t2.uid, "手动下一首应切歌；单曲循环只影响自动续播")
        XCTAssertTrue(player.isPlaying)
    }

    func testRepeatNoneStopsAtEnd() throws {
        let t1 = try makeTrack(name: "one.wav", seconds: 1)
        let t2 = try makeTrack(name: "two.wav", seconds: 1)
        let player = PlayerController(context: context, defaults: defaults)
        player.setRepeat(.none)

        player.play(list: [t1, t2], startAt: 0)
        player.playNext()
        XCTAssertEqual(player.currentTrack?.uid, t2.uid)

        player.playNext()
        XCTAssertFalse(player.isPlaying, "顺序播放结束后应停止")
        XCTAssertEqual(player.currentTime, 0)
    }

    func testShuffleKeepsCurrentTrack() throws {
        let t1 = try makeTrack(name: "one.wav", seconds: 1)
        let t2 = try makeTrack(name: "two.wav", seconds: 1)
        let t3 = try makeTrack(name: "three.wav", seconds: 1)
        let player = PlayerController(context: context, defaults: defaults)

        player.play(list: [t1, t2, t3], startAt: 1)
        XCTAssertEqual(player.currentTrack?.uid, t2.uid)

        player.setShuffled(true)
        XCTAssertTrue(player.isShuffled)
        XCTAssertEqual(player.currentTrack?.uid, t2.uid, "开启随机播放不应打断当前曲目")
        XCTAssertEqual(player.queue.count, 3)
    }

    func testShuffleNextPicksAnotherTrack() throws {
        let a = try makeTrack(name: "a.wav", seconds: 1)
        let b = try makeTrack(name: "b.wav", seconds: 1)
        let c = try makeTrack(name: "c.wav", seconds: 1)
        let player = PlayerController(context: context, defaults: defaults)
        player.play(list: [a, b, c], startAt: 0)
        player.setShuffled(true)

        for _ in 0..<30 {
            let previous = player.currentTrack?.uid
            player.playNext()
            XCTAssertNotNil(player.currentTrack, "随机播放不应在队尾停止")
            XCTAssertNotEqual(player.currentTrack?.uid, previous, "随机下一首不应是当前曲目")
        }
    }

    func testShufflePreviousPicksAnotherTrack() throws {
        let a = try makeTrack(name: "a.wav", seconds: 1)
        let b = try makeTrack(name: "b.wav", seconds: 1)
        let c = try makeTrack(name: "c.wav", seconds: 1)
        let player = PlayerController(context: context, defaults: defaults)
        player.play(list: [a, b, c], startAt: 1)
        player.setShuffled(true)

        for _ in 0..<30 {
            let previous = player.currentTrack?.uid
            player.playPrevious()
            XCTAssertNotNil(player.currentTrack)
            XCTAssertNotEqual(player.currentTrack?.uid, previous, "随机上一首不应是当前曲目")
        }
    }

    func testShuffleSingleTrackReplaysIt() throws {
        let a = try makeTrack(name: "a.wav", seconds: 1)
        let player = PlayerController(context: context, defaults: defaults)
        player.play(list: [a], startAt: 0)
        player.setShuffled(true)

        player.playNext()
        XCTAssertEqual(player.currentTrack?.uid, a.uid)
        XCTAssertEqual(player.queueIndex, 0)
    }

    func testPreviousAfterReorderIgnoresThreeSecondRestart() async throws {
        let a = try makeTrack(name: "a.wav", seconds: 30)
        let b = try makeTrack(name: "b.wav", seconds: 30)
        let c = try makeTrack(name: "c.wav", seconds: 30)
        let d = try makeTrack(name: "d.wav", seconds: 30)
        let player = PlayerController(context: context, defaults: defaults)
        player.play(list: [a, b, c, d], startAt: 2)
        XCTAssertEqual(player.currentTrack?.uid, c.uid)

        player.seek(10)
        _ = await waitUntil { player.currentTime > 3 }

        // 把当前曲目下面的 d 拖到它上面
        player.moveQueueItems(from: IndexSet(integer: 3), to: 2)
        XCTAssertEqual(player.queue.map(\.uid), [a.uid, b.uid, d.uid, c.uid])
        XCTAssertEqual(player.queueIndex, 3)

        // 即使已经播过 3 秒，拖拽后的第一次“上一曲”也应回到 d
        player.playPrevious()
        XCTAssertEqual(player.currentTrack?.uid, d.uid)
    }

    func testPreviousAlwaysGoesToPreviousTrack() async throws {
        let a = try makeTrack(name: "a.wav", seconds: 30)
        let b = try makeTrack(name: "b.wav", seconds: 30)
        let player = PlayerController(context: context, defaults: defaults)
        player.play(list: [a, b], startAt: 1)

        player.seek(10)
        _ = await waitUntil { player.currentTime > 3 }

        player.playPrevious()
        XCTAssertEqual(player.currentTrack?.uid, a.uid, "上一首应始终切到上一曲，而不是重播当前曲目")
    }

    func testPlayNextTrackMovesExistingTrackAfterCurrent() throws {
        let a = try makeTrack(name: "a.wav", seconds: 1)
        let b = try makeTrack(name: "b.wav", seconds: 1)
        let c = try makeTrack(name: "c.wav", seconds: 1)
        let player = PlayerController(context: context, defaults: defaults)
        player.play(list: [a, b, c], startAt: 0)

        player.playNext(c)

        XCTAssertEqual(player.queue.map(\.uid), [a.uid, c.uid, b.uid])
        XCTAssertEqual(player.currentTrack?.uid, a.uid)

        player.playNext()
        XCTAssertEqual(player.currentTrack?.uid, c.uid)
    }

    func testPlayNextTrackInsertsANewTrack() throws {
        let a = try makeTrack(name: "a.wav", seconds: 1)
        let b = try makeTrack(name: "b.wav", seconds: 1)
        let d = try makeTrack(name: "d.wav", seconds: 1)
        let player = PlayerController(context: context, defaults: defaults)
        player.play(list: [a, b], startAt: 0)

        player.playNext(d)

        XCTAssertEqual(player.queue.map(\.uid), [a.uid, d.uid, b.uid])
        player.playNext()
        XCTAssertEqual(player.currentTrack?.uid, d.uid)
    }

    func testPlayNextTrackWorksWhileShuffled() throws {
        let a = try makeTrack(name: "a.wav", seconds: 1)
        let b = try makeTrack(name: "b.wav", seconds: 1)
        let c = try makeTrack(name: "c.wav", seconds: 1)
        let player = PlayerController(context: context, defaults: defaults)
        player.play(list: [a, b, c], startAt: 0)
        player.setShuffled(true)

        player.playNext(c)
        player.playNext()

        XCTAssertEqual(player.currentTrack?.uid, c.uid, "随机模式下也应先播指定曲目")
    }

    func testPlayNextTrackStartsPlaybackWhenQueueIsEmpty() throws {
        let a = try makeTrack(name: "a.wav", seconds: 1)
        let player = PlayerController(context: context, defaults: defaults)

        player.playNext(a)

        XCTAssertEqual(player.currentTrack?.uid, a.uid)
        XCTAssertTrue(player.isPlaying)
    }

    func testQueueIsPersistedAndRestored() async throws {
        let t1 = try makeTrack(name: "one.wav", seconds: 2)
        let t2 = try makeTrack(name: "two.wav", seconds: 1)
        let player = PlayerController(context: context, defaults: defaults)
        player.play(list: [t1, t2], startAt: 0)

        XCTAssertEqual(defaults.stringArray(forKey: "player.queue.trackIDs"),
                       [t1.uid.uuidString, t2.uid.uuidString])

        player.seek(1.0)
        let seeked = await waitUntil { abs(player.currentTime - 1.0) < 0.2 }
        XCTAssertTrue(seeked)
        player.pause()

        let relaunched = PlayerController(context: context, defaults: defaults)
        relaunched.restoreLastSession()
        XCTAssertEqual(relaunched.queue.map { $0.uid }, [t1.uid, t2.uid])
        XCTAssertEqual(relaunched.currentTrack?.uid, t1.uid)
        XCTAssertFalse(relaunched.isPlaying, "冷启动恢复不应自动播放")
        XCTAssertTrue(relaunched.duration > 0)
        XCTAssertEqual(relaunched.currentTime, 1.0, accuracy: 0.2, "应恢复上次播放位置")

        // 真实播放也必须从保存位置继续，而不是 UI 显示 1 秒、声音从 0 开始。
        relaunched.togglePlay()
        let resumed = await waitUntil({ relaunched.currentTime > 1.05 }, timeout: 0.8)
        XCTAssertTrue(resumed, "恢复后播放应从上次位置继续，实际为 \(relaunched.currentTime)")
        relaunched.pause()
    }

    func testRemoveFromQueueAdvancesCurrentTrack() throws {
        let t1 = try makeTrack(name: "one.wav", seconds: 1)
        let t2 = try makeTrack(name: "two.wav", seconds: 1)
        let player = PlayerController(context: context, defaults: defaults)

        player.play(list: [t1, t2], startAt: 0)
        player.removeFromQueue(at: 0)

        XCTAssertEqual(player.queue.count, 1)
        XCTAssertEqual(player.currentTrack?.uid, t2.uid, "移除当前曲目后应继续播放下一首")
        XCTAssertTrue(player.isPlaying)

        player.clearQueue()
        XCTAssertTrue(player.queue.isEmpty)
        XCTAssertNil(player.currentTrack)
        XCTAssertFalse(player.isPlaying)
    }

    func testToggleFavorite() throws {
        let track = try makeTrack(name: "favorite.wav", seconds: 1)
        let player = PlayerController(context: context, defaults: defaults)
        player.play(list: [track], startAt: 0)

        player.toggleFavorite()
        XCTAssertTrue(track.isFavorite)
        XCTAssertTrue(player.currentTrack?.isFavorite == true)

        player.toggleFavorite()
        XCTAssertFalse(track.isFavorite)
    }

    func testVolumeAndMuteArePersisted() throws {
        let player = PlayerController(context: context, defaults: defaults)
        player.setVolume(0.35)
        XCTAssertEqual(defaults.double(forKey: "player.volume"), 0.35, accuracy: 0.0001)

        player.setMuted(true)
        XCTAssertTrue(player.isMuted)

        let relaunched = PlayerController(context: context, defaults: defaults)
        XCTAssertEqual(relaunched.volume, 0.35, accuracy: 0.0001, "音量应在重启后保留")
    }

    func testPlayingMissingTrackMarksItMissingImmediately() throws {
        let track = Track(
            title: "gone",
            filePath: "/tmp/whale-song-missing-\(UUID().uuidString).wav"
        )
        context.insert(track)
        let player = PlayerController(context: context, defaults: defaults)

        player.play(list: [track], startAt: 0)

        XCTAssertTrue(track.isMissing, "播放前发现文件不存在时应立即标记丢失")
        XCTAssertNil(player.currentTrack)
    }


    func testPlayingTrackClearsStaleMissingStatus() throws {
        let track = try makeTrack(name: "not-missing.wav", seconds: 1)
        track.isMissing = true
        try context.save()
        let player = PlayerController(context: context, defaults: defaults)

        player.play(list: [track], startAt: 0)

        XCTAssertFalse(track.isMissing, "文件实际存在时应立即清除误标的丢失状态")
        XCTAssertEqual(player.currentTrack?.uid, track.uid)
    }


    func testAllMissingQueueStopsInsteadOfRecursing() throws {
        let t1 = try makeTrack(name: "gone-one.wav", seconds: 1)
        let t2 = try makeTrack(name: "gone-two.wav", seconds: 1)
        let player = PlayerController(context: context, defaults: defaults)
        player.play(list: [t1, t2], startAt: 0)

        try FileManager.default.removeItem(at: t1.fileURL)
        try FileManager.default.removeItem(at: t2.fileURL)
        player.repeatMode = .all

        player.playNext()

        XCTAssertNil(player.currentTrack, "全部丢失后应停止播放，而不是在队列里无限递归")
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(player.queue.count, 2, "丢失曲目应保留在队列里显示标记，而不是被过滤")
        XCTAssertTrue(t1.isMissing)
        XCTAssertTrue(t2.isMissing)
    }

    func testRemovingCurrentFileDuringPlaybackStopsCleanly() async throws {
        let track = try makeTrack(name: "usb-gone.wav", seconds: 2)
        let player = PlayerController(context: context, defaults: defaults)
        player.play(list: [track], startAt: 0)
        XCTAssertTrue(player.isPlaying)

        try FileManager.default.removeItem(at: track.fileURL)

        let stopped = await waitUntil({
            player.currentTrack == nil && !player.isPlaying
        }, timeout: 3.5)
        XCTAssertTrue(stopped, "播放中文件被移除后应自动停止，而不是一直卡在播放状态")
        XCTAssertTrue(track.isMissing)
    }

}
