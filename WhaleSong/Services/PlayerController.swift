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
    /// 当前 item 的频谱采集器；tap 常驻 item，播放界面关闭时只停用分析。
    private(set) var spectrumTap: AudioSpectrumTap?
    private var wantsSpectrumAnalysis = false
    private var timeObserverToken: Any?
    private var itemFailureObserver: NSObjectProtocol?
    private var lastExistenceCheck = Date.distantPast
    private var lastPositionPersist = Date.distantPast
    private var isRestoringPosition = false
    private var isSeeking = false
    private var pendingRestore: (item: AVPlayerItem, seconds: Double)?
    private var itemStatusObservation: NSKeyValueObservation?
    private var restoreSeekRequested = false
    private var playAfterRestore = false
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
    private static let currentIDKey = "player.currentTrackID"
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
        syncMissingStatus(in: list)
        guard !list.isEmpty else { return }
        let safeIndex = min(max(index, 0), list.count - 1)
        queuedNextTrackID = nil
        // 保留丢失曲目，让播放列表能显示“文件丢失”标记；播放时再跳过。
        queue = list
        queueIndex = safeIndex
        loadCurrent()
        playCurrent()
    }

    /// 由外部事件（如耳机断开）暂停播放
    func pause() {
        guard isPlaying else { return }
        player.pause()
        isPlaying = false
        persistPlaybackPosition()
        updateSpectrumActivity()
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
        if pendingRestore != nil {
            playAfterRestore = true
            return
        }
        syncMissingStatus(in: [track])
        guard track.exists else {
            playNext()
            return
        }
        if isPlaying {
            player.pause()
            isPlaying = false
            persistPlaybackPosition()
            updateSpectrumActivity()
            notifyPlaybackObserver()
        } else {
            player.play()
            isPlaying = true
            updateSpectrumActivity()
            notifyPlaybackObserver()
        }
    }

    func playNext() {
        guard !queue.isEmpty else { return }
        if let queuedNextTrackID {
            self.queuedNextTrackID = nil
            if let index = queue.firstIndex(where: { $0.uid == queuedNextTrackID }) {
                queueIndex = index
                if queue[index].exists {
                    loadCurrent()
                    playCurrent()
                    return
                }
                syncMissingStatus(in: [queue[index]])
            }
        }

        advanceToPlayable(direction: .forward, allowWrap: repeatMode != .none, stopIfNone: true)
    }

    /// 「下一首播放」：把曲目插到当前曲目后面，并保证下一次切歌先播它
    func playNext(_ track: Track) {
        syncMissingStatus(in: [track])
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
        advanceToPlayable(direction: .backward, allowWrap: repeatMode == .all, stopIfNone: false)
    }

    func seek(_ seconds: Double) {
        guard currentTrack != nil else { return }
        let target = CMTime(seconds: min(max(seconds, 0), max(duration, 0)), preferredTimescale: 600)
        isSeeking = true
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                self?.isSeeking = false
                self?.currentTime = seconds
                self?.persistPlaybackPosition()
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

    /// 播放界面打开：开始分析当前 item 的 PCM。
    func startSpectrumTap() {
        wantsSpectrumAnalysis = true
        updateSpectrumActivity()
    }

    /// 播放界面关闭：停止分析，但保留 tap，避免修改 audioMix 造成卡顿。
    func stopSpectrumTap() {
        wantsSpectrumAnalysis = false
        updateSpectrumActivity()
    }

    private func discardSpectrumTap() {
        spectrumTap?.detach()
        spectrumTap = nil
    }

    /// 创建播放条目时顺手挂 tap；不修改正在播放的 item.audioMix。
    private func makeItem(for url: URL) -> AVPlayerItem {
        let asset = AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset)
        let next = AudioSpectrumTap()
        if next.attach(to: item, asset: asset) {
            // 旧 tap 只停用、不摘 audioMix，避免播放器重配；它会随旧 item 一起释放
            spectrumTap?.setActive(false)
            spectrumTap = next
            next.setActive(wantsSpectrumAnalysis && isPlaying)
        }
        return item
    }

    func clearQueue() {
        cancelPendingRestore()
        queuedNextTrackID = nil
        queue = []
        queueIndex = 0
        currentTrack = nil
        isPreparingTrack = false
        player.replaceCurrentItem(with: nil)
        clearItemFailureObserver()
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
            cancelPendingRestore()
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
        syncMissingStatus(in: tracks)
        queue = tracks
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
        cancelPendingRestore()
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
        player.replaceCurrentItem(with: item)
        installItemFailureObserver(for: item)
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

    /// 播放前用磁盘实际状态校正 isMissing：
    /// 文件不在了立即标记丢失；之前误标但文件其实存在的，立即清掉。
    private func syncMissingStatus(in tracks: [Track]) {
        var changed = false
        for track in tracks {
            let missing = !track.exists
            if track.isMissing != missing {
                track.isMissing = missing
                changed = true
            }
        }
        if changed { try? context.save() }
    }

    /// 暂停时同时停掉频谱分析并清空电平，恢复播放时再启动。
    private func updateSpectrumActivity() {
        spectrumTap?.setActive(wantsSpectrumAnalysis && isPlaying)
    }

    private enum QueueDirection {
        case forward
        case backward
    }

    /// 顺序/随机找下一首真正存在的曲目；找不到时按调用方要求停止播放。
    /// 所有缺失曲目会先被同步标记，避免在 queue 里空转。
    private func advanceToPlayable(
        direction: QueueDirection,
        allowWrap: Bool,
        stopIfNone: Bool
    ) {
        guard !queue.isEmpty else {
            if stopIfNone { stopForNoPlayableTracks() }
            return
        }

        syncMissingStatus(in: queue)

        let candidates: [Int]
        if isShuffled {
            var shuffled = Array(queue.indices).shuffled()
            if shuffled.count > 1 {
                shuffled.removeAll { $0 == queueIndex }
            }
            candidates = shuffled
        } else {
            var indices: [Int] = []
            switch direction {
            case .forward:
                if queueIndex + 1 < queue.count {
                    indices.append(contentsOf: (queueIndex + 1)..<queue.count)
                }
                if allowWrap, queueIndex > 0 {
                    indices.append(contentsOf: 0..<queueIndex)
                }
            case .backward:
                if queueIndex > 0 {
                    indices.append(contentsOf: (0..<queueIndex).reversed())
                }
                if allowWrap, queueIndex + 1 < queue.count {
                    indices.append(contentsOf: ((queueIndex + 1)..<queue.count).reversed())
                }
            }
            if allowWrap, queue.indices.contains(queueIndex) {
                indices.append(queueIndex) // 单曲循环/仅当前可用时允许重播
            }
            candidates = indices
        }

        for index in candidates {
            let track = queue[index]
            guard track.exists else {
                syncMissingStatus(in: [track])
                continue
            }
            queueIndex = index
            loadCurrent()
            playCurrent()
            return
        }

        let currentMissing = currentTrack.map { !$0.exists } ?? true
        if stopIfNone || currentMissing {
            stopForNoPlayableTracks()
        }
    }

    /// 队列里没有任何可用文件：停止并清空当前播放，避免递归切歌或界面卡死。
    private func stopForNoPlayableTracks() {
        cancelPendingRestore()
        player.pause()
        player.replaceCurrentItem(with: nil)
        clearItemFailureObserver()
        discardSpectrumTap()
        isPlaying = false
        isPreparingTrack = false
        currentTrack = nil
        currentTime = 0
        duration = 0
        updateSpectrumActivity()
        persistQueue()
        notifyPlaybackObserver()
    }

    /// U 盘/外置盘被拔出时 AVPlayer 会报 item 播放失败；这里立即校正并切歌或停止。
    private func installItemFailureObserver(for item: AVPlayerItem) {
        clearItemFailureObserver()
        itemFailureObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleCurrentTrackUnavailable()
            }
        }
    }

    private func clearItemFailureObserver() {
        itemFailureObserver.map { NotificationCenter.default.removeObserver($0) }
        itemFailureObserver = nil
    }

    private func handleCurrentTrackUnavailable() {
        guard let track = currentTrack else { return }
        // 网络卷暂时离线按“不可达”处理，不标记丢失。
        if let folder = track.folder, folder.isNetworkVolume, !folder.isVolumeMounted {
            return
        }
        syncMissingStatus(in: [track])
        guard !track.exists else { return }
        advanceToPlayable(direction: .forward, allowWrap: repeatMode != .none, stopIfNone: true)
    }

    private func playCurrent() {
        guard let track = currentTrack else { return }
        syncMissingStatus(in: [track])
        guard track.exists else {
            advanceToPlayable(direction: .forward, allowWrap: repeatMode != .none, stopIfNone: true)
            return
        }
        track.playCount += 1
        track.lastPlayedAt = .now
        try? context.save()
        player.play()
        isPlaying = true
        updateSpectrumActivity()
        notifyPlaybackObserver()
    }

    private func setupTimeObserver() {
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserverToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            let seconds = time.isValid && time.seconds.isFinite ? max(time.seconds, 0) : nil
            Task { @MainActor in
                guard let self, !self.isSeeking, !self.isRestoringPosition else { return }
                if self.isPlaying, let track = self.currentTrack {
                    let now = Date()
                    if now.timeIntervalSince(self.lastExistenceCheck) >= 1.0 {
                        self.lastExistenceCheck = now
                        if !track.exists,
                           !(track.folder?.isNetworkVolume == true && track.folder?.isVolumeMounted == false) {
                            self.handleCurrentTrackUnavailable()
                            return
                        }
                    }
                }
                if let seconds {
                    self.currentTime = seconds
                    if self.isPlaying,
                       Date().timeIntervalSince(self.lastPositionPersist) >= 5 {
                        self.lastPositionPersist = .now
                        self.persistPlaybackPosition()
                    }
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
        if currentTrack != nil {
            persistPlaybackPosition()
        } else {
            // 当前曲目为空时清掉旧路径和旧位置，避免下次启动恢复出幽灵曲目。
            defaults.removeObject(forKey: Self.currentIDKey)
            defaults.removeObject(forKey: Self.currentPathKey)
            defaults.removeObject(forKey: Self.positionKey)
        }
    }

    /// 保存当前曲目的身份和播放位置；身份优先用 UUID，路径只做兼容兜底。
    private func persistPlaybackPosition() {
        guard let track = currentTrack else { return }
        defaults.set(track.uid.uuidString, forKey: Self.currentIDKey)
        defaults.set(track.filePath, forKey: Self.currentPathKey)
        let position = currentTime.isFinite ? max(0, currentTime) : 0
        defaults.set(position, forKey: Self.positionKey)
    }

    /// AVPlayer 在 item 还没有 readyToPlay 时执行 seek 可能直接返回失败，
    /// 结果就是进度保存了、冷启动却从 0 开始。这里等 item 就绪后再 seek。
    private func beginRestoreSeek(on item: AVPlayerItem, to seconds: Double) {
        pendingRestore = (item, seconds)
        restoreSeekRequested = false
        playAfterRestore = false
        isRestoringPosition = true
        itemStatusObservation?.invalidate()
        itemStatusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            Task { @MainActor [weak self] in
                guard let self,
                      self.pendingRestore?.item === item else { return }
                switch item.status {
                case .readyToPlay:
                    self.performRestoreSeek(on: item, to: seconds)
                case .failed:
                    self.cancelPendingRestore()
                    self.notifyPlaybackObserver()
                default:
                    break
                }
            }
        }
    }

    private func performRestoreSeek(on item: AVPlayerItem, to seconds: Double) {
        guard pendingRestore?.item === item, !restoreSeekRequested else { return }
        restoreSeekRequested = true
        player.seek(
            to: CMTime(seconds: seconds, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        ) { [weak self] finished in
            Task { @MainActor [weak self] in
                guard let self,
                      self.pendingRestore?.item === item else { return }
                if finished {
                    self.currentTime = seconds
                }
                let shouldPlay = self.playAfterRestore
                self.cancelPendingRestore()
                self.notifyPlaybackObserver()
                if shouldPlay {
                    self.player.play()
                    self.isPlaying = true
                    self.updateSpectrumActivity()
                    self.notifyPlaybackObserver()
                }
            }
        }
    }

    private func cancelPendingRestore() {
        pendingRestore = nil
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        restoreSeekRequested = false
        playAfterRestore = false
        isRestoringPosition = false
    }

    /// 冷启动时恢复上次的播放队列（不自动播放）
    func restoreLastSession() {
        guard queue.isEmpty else { return }
        let raw = defaults.stringArray(forKey: Self.queueKey) ?? []
        guard !raw.isEmpty else { return }
        let ids = raw.compactMap { UUID(uuidString: $0) }
        guard !ids.isEmpty else { return }
        // 只查队列里的曲目，避免启动时把整个资料库（含封面）都加载进内存。
        var seen: Set<UUID> = []
        let uniqueIDs = ids.filter { seen.insert($0).inserted }
        let idSet = Set(uniqueIDs)
        let descriptor = FetchDescriptor<Track>(
            predicate: #Predicate<Track> { uniqueIDs.contains($0.uid) }
        )
        let fetched: [Track]
        do {
            fetched = try context.fetch(descriptor)
        } catch {
            // predicate 无法执行时退化为全量过滤，保证队列仍能恢复。
            let allTracks = (try? context.fetch(FetchDescriptor<Track>())) ?? []
            fetched = allTracks.filter { idSet.contains($0.uid) }
        }

        let order = Dictionary(
            uniqueKeysWithValues: uniqueIDs.enumerated().map { ($0.element, $0.offset) }
        )
        let restored = fetched.sorted {
            (order[$0.uid] ?? .max) < (order[$1.uid] ?? .max)
        }
        syncMissingStatus(in: restored)
        queue = restored
        queueIndex = 0
        guard !queue.isEmpty else { return }

        // 优先按 UUID 找回当前曲目；旧版本没有 currentTrackID 时回退到路径。
        let savedID = defaults.string(forKey: Self.currentIDKey).flatMap(UUID.init)
        let savedPath = defaults.string(forKey: Self.currentPathKey)
        let currentIndex = savedID.flatMap { id in
            queue.firstIndex(where: { $0.uid == id })
        } ?? savedPath.flatMap { path in
            queue.firstIndex(where: { $0.filePath == path })
        }

        if let idx = currentIndex {
            queueIndex = idx
            let track = queue[idx]
            // 丢失曲目仍保留在队列里，但不要把它设置成当前播放。
            if track.exists {
                currentTrack = track
                duration = track.duration
                let rawPosition = defaults.double(forKey: Self.positionKey)
                currentTime = rawPosition.isFinite
                    ? max(0, min(rawPosition, duration))
                    : 0
                let item = makeItem(for: track.fileURL)
                player.replaceCurrentItem(with: item)
                beginRestoreSeek(on: item, to: currentTime)
                player.volume = Float(volume)
                player.isMuted = isMuted
            }
        }
        notifyPlaybackObserver()
    }
}
