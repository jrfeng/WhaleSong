import AVFoundation
import Foundation
import SwiftData

/// 播放控制器：队列、播放/暂停、上下曲、随机、循环、进度与音量
@MainActor
@Observable
final class PlayerController {
    // 状态
    var isPlaying = false
    var currentTime: Double = 0
    var duration: Double = 0
    var volume: Double
    var isMuted: Bool
    var repeatMode: RepeatMode
    var isShuffled: Bool
    var queue: [Track] = []
    var queueIndex: Int = 0          // 指向 queue 中的曲目
    var currentTrack: Track?
    /// 云端曲目正在下载、准备播放
    var isPreparingTrack = false

    // 播放顺序（随机模式下是索引重排）

    private let player = AVPlayer()
    /// 播放界面打开期间才存在的频谱采集器；关闭时 detach 并丢弃。
    private(set) var spectrumTap: AudioSpectrumTap?
    private var wantsSpectrumTap = false
    private var itemStatusObservation: NSKeyValueObservation?
    private var timeObserverToken: Any?
    private var isSeeking = false
    /// 「下一首播放」指定的一次性曲目
    private var queuedNextTrackID: UUID?
    private let context: ModelContext
    private let defaults: UserDefaults

    /// 播放状态回调：供系统「正在播放」媒体中心（MPNowPlayingInfoCenter）同步
    var playbackObserver: ((_ track: Track?, _ isPlaying: Bool, _ elapsed: Double, _ duration: Double) -> Void)?
    /// 切歌 / seek 时自增，供「正在播放」判断是否需要重新发布
    private(set) var playbackRevision = 0

    private func notifyPlaybackObserver() {
        playbackObserver?(currentTrack, isPlaying, currentTime, duration)
    }

    private static let queueKey = "player.queue.trackIDs"
    private static let currentPathKey = "player.currentTrackPath"
    private static let positionKey = "player.lastPosition"
    private static let volumeKey = "player.volume"
    private static let repeatKey = "player.repeatMode"
    private static let shuffleKey = "player.shuffle"

    init(context: ModelContext, defaults: UserDefaults = .standard) {
        self.context = context
        self.defaults = defaults
        volume = defaults.object(forKey: Self.volumeKey) as? Double ?? 0.8
        isMuted = false
        repeatMode = RepeatMode(rawValue: defaults.string(forKey: Self.repeatKey) ?? "") ?? .all
        isShuffled = defaults.bool(forKey: Self.shuffleKey)
        player.automaticallyWaitsToMinimizeStalling = false
        player.volume = Float(volume)
        setupTimeObserver()
        observeEndOfPlayback()
    }

    // MARK: - 播放控制

    /// 播放给定列表，从 index 开始
    func play(list: [Track], startAt index: Int) {
        let playable = list.filter { $0.exists }
        guard !playable.isEmpty else { return }
        let safeIndex = min(max(index, 0), playable.count - 1)
        queuedNextTrackID = nil
        queue = playable
        queueIndex = safeIndex
        loadCurrent()
        playCurrent()
    }

    /// 由外部事件（如耳机断开）暂停播放
    func pause() {
        guard isPlaying else { return }
        player.pause()
        isPlaying = false
        notifyPlaybackObserver()
    }

    func togglePlay() {
        guard let track = currentTrack else {
            guard !queue.isEmpty else { return }
            queueIndex = 0
            loadCurrent()
            playCurrent()
            return
        }
        guard track.exists else { playNext(); return }
        if isPlaying {
            player.pause()
            isPlaying = false
            notifyPlaybackObserver()
        } else {
            player.play()
            isPlaying = true
            notifyPlaybackObserver()
        }
    }

    func playNext() {
        guard !queue.isEmpty else { return }
        if let queuedNextTrackID {
            self.queuedNextTrackID = nil
            if let index = queue.firstIndex(where: { $0.uid == queuedNextTrackID }) {
                queueIndex = index
                loadCurrent()
                playCurrent()
                return
            }
        }

        if isShuffled {
            queueIndex = randomIndex(excluding: queueIndex)
            loadCurrent()
            playCurrent()
            return
        }
        if queueIndex + 1 < queue.count {
            queueIndex += 1
        } else if repeatMode != .none {
            queueIndex = 0
        } else {
            // 列表播放结束
            player.pause()
            player.seek(to: .zero)
            isPlaying = false
            currentTime = 0
            notifyPlaybackObserver()
            return
        }
        loadCurrent()
        playCurrent()
    }

    /// 「下一首播放」：把曲目插到当前曲目后面，并保证下一次切歌先播它
    func playNext(_ track: Track) {
        guard track.exists else { return }

        guard !queue.isEmpty, currentTrack != nil else {
            play(list: [track], startAt: 0)
            return
        }

        if track.uid == currentTrack?.uid { return }

        if let existing = queue.firstIndex(where: { $0.uid == track.uid }) {
            queue.remove(at: existing)
            if existing < queueIndex { queueIndex -= 1 }
        }

        let insertIndex = min(queueIndex + 1, queue.count)
        queue.insert(track, at: insertIndex)
        queuedNextTrackID = track.uid
        persistQueue()
        notifyPlaybackObserver()
    }

    func playPrevious() {
        guard !queue.isEmpty else { return }
        if isShuffled {
            queueIndex = randomIndex(excluding: queueIndex)
            loadCurrent()
            playCurrent()
            return
        }
        if queueIndex > 0 {
            queueIndex -= 1
        } else if repeatMode == .all {
            queueIndex = queue.count - 1
        } else {
            // 已经是第一首且不循环：保持当前播放，不要重播
            return
        }
        loadCurrent()
        playCurrent()
    }

    func seek(_ seconds: Double) {
        guard currentTrack != nil else { return }
        let target = CMTime(seconds: min(max(seconds, 0), max(duration, 0)), preferredTimescale: 600)
        isSeeking = true
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                self?.isSeeking = false
                self?.currentTime = seconds
                self?.playbackRevision &+= 1
                self?.notifyPlaybackObserver()
            }
        }
    }

    func skipForward(_ seconds: Double = 10) { seek(currentTime + seconds) }
    func skipBackward(_ seconds: Double = 10) { seek(currentTime - seconds) }

    /// 收藏 / 取消收藏当前正在播放的曲目
    func toggleFavorite() {
        guard let track = currentTrack else { return }
        track.isFavorite.toggle()
        try? context.save()
        notifyPlaybackObserver()
    }

    func setVolume(_ value: Double) {
        volume = min(max(value, 0), 1)
        player.volume = Float(volume)
        defaults.set(volume, forKey: Self.volumeKey)
        if volume > 0 && isMuted { toggleMute() }
    }

    func toggleMute() {
        isMuted.toggle()
        player.isMuted = isMuted
    }

    func setShuffled(_ value: Bool) {
        isShuffled = value
        defaults.set(value, forKey: Self.shuffleKey)
        notifyPlaybackObserver()
    }

    func setMuted(_ value: Bool) {
        isMuted = value
        player.isMuted = value
    }

    func setRepeat(_ mode: RepeatMode) {
        repeatMode = mode
        defaults.set(mode.rawValue, forKey: Self.repeatKey)
        notifyPlaybackObserver()
    }

    func cycleRepeat() {
        let modes = RepeatMode.allCases
        let index = (modes.firstIndex(of: repeatMode) ?? 0) + 1
        let next = modes[index % modes.count]
        repeatMode = next
        defaults.set(next.rawValue, forKey: Self.repeatKey)
    }

    func toggleShuffle() {
        isShuffled.toggle()
        defaults.set(isShuffled, forKey: Self.shuffleKey)
        notifyPlaybackObserver()
    }

    /// 播放列表拖拽排序：只在非随机模式下可用，保持当前曲目跟随条目移动
    func moveQueueItems(from source: IndexSet, to destination: Int) {
        guard !queue.isEmpty,
              source.count == 1,
              let from = source.first,
              queue.indices.contains(from),
              destination != from else { return }

        var newQueue = queue
        newQueue.move(fromOffsets: source, toOffset: destination)
        guard newQueue.count == queue.count else { return }

        // SwiftUI 的 destination 是“移除前”的插入位置，换算成 SnowPlayer 的“最终下标”
        let toPosition = destination > from ? destination - 1 : destination

        queue = newQueue
        updatePlayPosition(from: from, to: toPosition)
        persistQueue()
        notifyPlaybackObserver()
    }

    /// 与 SnowPlayer 的 `updatePlayPosition(fromPosition:toPosition:)` 一致：
    /// 拖到当前曲目之前/之后的条目会把当前下标挤动；拖当前曲目自己则落到目标位置。
    private func updatePlayPosition(from fromPosition: Int, to toPosition: Int) {
        let playPosition = queueIndex
        if playPosition > max(fromPosition, toPosition) || playPosition < min(fromPosition, toPosition) {
            return
        }
        if fromPosition < playPosition {
            queueIndex = playPosition - 1
        } else if fromPosition == playPosition {
            queueIndex = toPosition
        } else {
            queueIndex = playPosition + 1
        }
    }

    /// 把播放队列整体替换为某个列表（用于播放歌单/筛选结果）
    /// 从队列里移除一首（重排播放顺序，必要时推进当前曲目）
    func removeFromQueue(at index: Int) {
        guard index >= 0, index < queue.count else { return }
        let wasCurrent = index == queueIndex
        let removedUID = queue[index].uid
        queue.remove(at: index)
        if queuedNextTrackID == removedUID { queuedNextTrackID = nil }

        guard !queue.isEmpty else {
            clearQueue()
            return
        }

        if index < queueIndex {
            queueIndex -= 1
        } else if wasCurrent {
            queueIndex = min(queueIndex, queue.count - 1)
            loadCurrent()
            playCurrent()
        }
        persistQueue()
        notifyPlaybackObserver()
    }

    // MARK: - 频谱

    /// 播放界面打开：为当前条目新建一个 AudioSpectrumTap；没有条目时等下次播放。
    func startSpectrumTap() {
        wantsSpectrumTap = true
        guard spectrumTap == nil else { return }
        guard let item = player.currentItem else { return }
        observeSpectrumTapItem(item)
    }

    /// 播放界面关闭：摘掉 tap 并丢弃当前 AudioSpectrumTap。
    func stopSpectrumTap() {
        wantsSpectrumTap = false
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        spectrumTap?.detach()
        spectrumTap = nil
    }

    private func discardSpectrumTap() {
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        spectrumTap?.detach()
        spectrumTap = nil
    }

    /// tap 只能在 item 成为 currentItem 且 ready 之后挂载；
    /// 在创建/替换 item 之前设置 audioMix 不会被播放器采用。
    private func observeSpectrumTapItem(_ item: AVPlayerItem) {
        itemStatusObservation?.invalidate()
        itemStatusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            guard item.status == .readyToPlay else { return }
            Task { @MainActor [weak self] in
                self?.installSpectrumTap(on: item)
            }
        }
        if item.status == .readyToPlay {
            installSpectrumTap(on: item)
        }
    }

    private func installSpectrumTap(on item: AVPlayerItem) {
        guard wantsSpectrumTap, spectrumTap == nil, player.currentItem === item else { return }
        let next = AudioSpectrumTap()
        guard next.attach(to: item) else { return }
        spectrumTap = next
    }

    /// 创建播放条目；tap 由 startSpectrumTap / ready 观察器在替换后挂载。
    private func makeItem(for url: URL) -> AVPlayerItem {
        let asset = AVURLAsset(url: url)
        return AVPlayerItem(asset: asset)
    }

    func clearQueue() {
        queuedNextTrackID = nil
        queue = []
        queueIndex = 0
        currentTrack = nil
        isPreparingTrack = false
        player.replaceCurrentItem(with: nil)
        discardSpectrumTap()
        player.pause()
        isPlaying = false
        currentTime = 0
        duration = 0
        persistQueue()
        notifyPlaybackObserver()
    }

    /// 曲目从资料库删除后同步播放队列。
    /// 如果被删的曲目正是当前播放的，停止播放并清空「正在播放」信息。
    func dropTracks(withIDs ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let currentRemoved = currentTrack.map { ids.contains($0.uid) } ?? false
        guard currentRemoved || queue.contains(where: { ids.contains($0.uid) }) else { return }

        if currentRemoved {
            queue.removeAll { ids.contains($0.uid) }
            queueIndex = 0
            currentTrack = nil
            isPreparingTrack = false
            player.replaceCurrentItem(with: nil)
            discardSpectrumTap()
            player.pause()
            isPlaying = false
            currentTime = 0
            duration = 0
            persistQueue()
            notifyPlaybackObserver()
            return
        }

        // 保留当前曲目和随机播放顺序，把旧下标映射到新队列
        var indexMap: [Int: Int] = [:]
        var newQueue: [Track] = []
        for (oldIndex, track) in queue.enumerated() where !ids.contains(track.uid) {
            indexMap[oldIndex] = newQueue.count
            newQueue.append(track)
        }
        let oldCurrentIndex = queueIndex
        queue = newQueue
        queueIndex = indexMap[oldCurrentIndex] ?? 0
        persistQueue()
        notifyPlaybackObserver()
    }

    func setQueue(_ tracks: [Track]) {
        queuedNextTrackID = nil
        queue = tracks.filter { $0.exists }
        queueIndex = 0
        notifyPlaybackObserver()
    }

    // MARK: - 内部

    /// 随机挑一个与当前不同的位置（参考 SnowPlayer 的 getRandomPosition）
    private func randomIndex(excluding position: Int) -> Int {
        guard queue.count > 1 else { return 0 }
        var next = Int.random(in: 0..<queue.count)
        while next == position { next = Int.random(in: 0..<queue.count) }
        return next
    }

    private func loadCurrent() {
        guard queue.indices.contains(queueIndex) else { return }
        let track = queue[queueIndex]
        currentTrack = track
        currentTime = 0
        duration = track.duration
        playbackRevision &+= 1

        prepare(track: track, url: track.fileURL)
    }

    /// iCloud 云端文件先下载，下载完成后真正开始播放
    private func prepare(track: Track, url: URL) {
        let state = CloudFileMonitor.shared.state(for: url)
        // 本地文件，或已经下载好的 iCloud 文件，都可以直接播放
        if state == .local || state == .downloaded {
            startPlayback(url: url)
            return
        }

        isPreparingTrack = true
        let uid = track.uid
        Task { @MainActor [weak self] in
            guard let self else { return }
            let downloaded = await CloudFileMonitor.shared.ensureDownloaded(url)
            // 等待期间用户已切歌就放弃这次准备
            guard self.currentTrack?.uid == uid else { return }
            self.isPreparingTrack = false
            guard downloaded else { return }
            self.startPlayback(url: url)
            if self.isPlaying {
                self.player.play()
            }
        }
    }

    private func startPlayback(url: URL) {
        let item = makeItem(for: url)
        if wantsSpectrumTap {
            discardSpectrumTap()
        }
        player.replaceCurrentItem(with: item)
        if wantsSpectrumTap {
            observeSpectrumTapItem(item)
        }
        player.volume = Float(volume)
        player.isMuted = isMuted

        // 精确时长
        Task { [weak self] in
            guard let self else { return }
            let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            if let precise = try? await asset.load(.duration), precise.seconds > 0, precise.seconds.isFinite {
                self.duration = precise.seconds
            }
        }
        persistQueue()
        notifyPlaybackObserver()
    }

    private func playCurrent() {
        guard let track = currentTrack, track.exists else {
            playNext()
            return
        }
        track.playCount += 1
        track.lastPlayedAt = .now
        try? context.save()
        player.play()
        isPlaying = true
        notifyPlaybackObserver()
    }

    private func setupTimeObserver() {
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserverToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            let seconds = time.isValid && time.seconds.isFinite ? max(time.seconds, 0) : nil
            Task { @MainActor in
                guard let self, !self.isSeeking else { return }
                if let seconds {
                    self.currentTime = seconds
                    self.notifyPlaybackObserver()
                }
            }
        }
    }

    private func observeEndOfPlayback() {
        NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPlaying else { return }
                self.currentTime = self.duration
                if self.repeatMode == .one {
                    self.seek(0)
                    self.player.play()
                    self.isPlaying = true
                    self.notifyPlaybackObserver()
                } else {
                    self.playNext()
                }
            }
        }
    }

    private func persistQueue() {
        let ids = queue.map { $0.uid.uuidString }
        defaults.set(ids, forKey: Self.queueKey)
        if let path = currentTrack?.filePath {
            defaults.set(path, forKey: Self.currentPathKey)
            defaults.set(currentTime, forKey: Self.positionKey)
        }
    }

    /// 冷启动时恢复上次的播放队列（不自动播放）
    func restoreLastSession() {
        guard queue.isEmpty else { return }
        let raw = defaults.stringArray(forKey: Self.queueKey) ?? []
        guard !raw.isEmpty else { return }
        let ids = raw.compactMap { UUID(uuidString: $0) }
        guard !ids.isEmpty else { return }
        let allTracks = (try? context.fetch(FetchDescriptor<Track>())) ?? []
        var restored = allTracks.filter { ids.contains($0.uid) }
        restored.sort { a, b in
            (ids.firstIndex(of: a.uid) ?? Int.max) < (ids.firstIndex(of: b.uid) ?? Int.max)
        }
        queue = restored.filter { $0.exists }
        queueIndex = 0
        guard !queue.isEmpty else { return }
        if let path = defaults.string(forKey: Self.currentPathKey),
           let idx = queue.firstIndex(where: { $0.filePath == path }) {
            queueIndex = idx
            currentTrack = queue[idx]
            duration = queue[idx].duration
            currentTime = min(defaults.double(forKey: Self.positionKey), duration)
            player.replaceCurrentItem(with: makeItem(for: queue[idx].fileURL))
            player.volume = Float(volume)
            player.isMuted = isMuted
        }
        notifyPlaybackObserver()
    }
}
