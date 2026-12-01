import AppKit
import Foundation
import MediaPlayer
import SwiftData

/// 「正在播放」条目：与 MPNowPlayingInfoCenter 解耦的纯数据，便于单元测试
struct NowPlayingInfo: Equatable {
    var contentIdentifier: String
    var title: String
    var artist: String
    var album: String
    var composer: String
    var genre: String
    var duration: Double
    var elapsed: Double
    var isPlaying: Bool
    var queueIndex: Int
    var queueCount: Int
    var isFavorite: Bool

    init(
        track: Track,
        isPlaying: Bool,
        elapsed: Double,
        duration: Double,
        queueIndex: Int,
        queueCount: Int
    ) {
        contentIdentifier = track.uid.uuidString
        title = track.displayTitle
        artist = track.displayArtist
        album = track.displayAlbum
        composer = track.composer
        genre = track.genre
        self.duration = duration > 0 ? duration : track.duration
        self.elapsed = max(elapsed, 0)
        self.isPlaying = isPlaying
        self.queueIndex = max(queueIndex, 0)
        self.queueCount = max(queueCount, 1)
        isFavorite = track.isFavorite
    }

    /// MPNowPlayingInfoCenter 需要的字典（封面另以 MPMediaItemArtwork 传入）
    var metadata: [String: Any] {
        var info: [String: Any] = [:]
        info[MPMediaItemPropertyTitle] = title
        info[MPMediaItemPropertyArtist] = artist
        info[MPMediaItemPropertyPlaybackDuration] = duration
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsed
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? 1.0 : 0.0
        info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = 1.0
        info[MPNowPlayingInfoPropertyPlaybackQueueIndex] = queueIndex
        info[MPNowPlayingInfoPropertyPlaybackQueueCount] = queueCount
        info[MPNowPlayingInfoPropertyIsLiveStream] = false
        info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.audio.rawValue
        info[MPNowPlayingInfoPropertyExternalContentIdentifier] = contentIdentifier
        if !album.isEmpty { info[MPMediaItemPropertyAlbumTitle] = album }
        if !composer.isEmpty { info[MPMediaItemPropertyComposer] = composer }
        if !genre.isEmpty { info[MPMediaItemPropertyGenre] = genre }
        return info
    }
}

/// 把播放状态同步到系统「正在播放」信息中心，并接管媒体键 / 控制中心 / 耳机按键的远程指令
@MainActor
@Observable
final class NowPlayingController {
    private let player: PlayerController
    private let context: ModelContext
    private let defaults: UserDefaults
    private let center = MPNowPlayingInfoCenter.default()
    private let commands = MPRemoteCommandCenter.shared()

    private static let enabledKey = "nowPlaying.enabled"

    private(set) var isEnabled: Bool
    private(set) var lastPublishedAt: Date?
    private(set) var publishedTitle: String?

    private var lastInfo: NowPlayingInfo?
    private var artworkTrackID: UUID?
    private var artwork: MPMediaItemArtwork?
    private var isInstalled = false

    init(player: PlayerController, context: ModelContext, defaults: UserDefaults = .standard) {
        self.player = player
        self.context = context
        self.defaults = defaults
        isEnabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
        install()
    }

    // MARK: - 开关

    func setEnabled(_ value: Bool) {
        isEnabled = value
        defaults.set(value, forKey: Self.enabledKey)
        if value {
            setCommandsEnabled(true)
            lastInfo = nil
            update(
                track: player.currentTrack,
                isPlaying: player.isPlaying,
                elapsed: player.currentTime,
                duration: player.duration
            )
        } else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            setCommandsEnabled(false)
            lastInfo = nil
            publishedTitle = nil
        }
    }

    func refresh() {
        lastInfo = nil
        update(
            track: player.currentTrack,
            isPlaying: player.isPlaying,
            elapsed: player.currentTime,
            duration: player.duration
        )
    }

    // MARK: - 装配

    private func install() {
        guard !isInstalled else { return }
        isInstalled = true
        player.playbackObserver = { [weak self] track, isPlaying, elapsed, duration in
            self?.update(track: track, isPlaying: isPlaying, elapsed: elapsed, duration: duration)
        }
        registerCommands()
        update(
            track: player.currentTrack,
            isPlaying: player.isPlaying,
            elapsed: player.currentTime,
            duration: player.duration
        )
    }

    private func registerCommands() {
        // 系统「正在播放」在 skip 命令启用时会用「±10 秒」替代上一首/下一首
        commands.skipForwardCommand.isEnabled = false
        commands.skipBackwardCommand.isEnabled = false

        commands.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.handlePlay() }
            return .success
        }
        commands.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.handlePause() }
            return .success
        }
        commands.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.handleToggle() }
            return .success
        }
        commands.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.player.playNext() }
            return .success
        }
        commands.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.player.playPrevious() }
            return .success
        }
        commands.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let seekEvent = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = seekEvent.positionTime
            Task { @MainActor in self?.player.seek(position) }
            return .success
        }
        commands.likeCommand.localizedTitle = String(localized: "收藏")
        commands.likeCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.setFavorite(true) }
            return .success
        }
        commands.dislikeCommand.localizedTitle = String(localized: "取消收藏")
        commands.dislikeCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.setFavorite(false) }
            return .success
        }
        commands.changeRepeatModeCommand.addTarget { [weak self] event in
            guard let repeatEvent = event as? MPChangeRepeatModeCommandEvent else { return .commandFailed }
            let mode: RepeatMode
            switch repeatEvent.repeatType {
            case .one: mode = .one
            case .all: mode = .all
            default: mode = .none
            }
            Task { @MainActor in self?.player.setRepeat(mode) }
            return .success
        }
        commands.changeShuffleModeCommand.addTarget { [weak self] event in
            guard let shuffleEvent = event as? MPChangeShuffleModeCommandEvent else { return .commandFailed }
            let enabled = shuffleEvent.shuffleType != .off
            Task { @MainActor in self?.player.setShuffled(enabled) }
            return .success
        }
    }

    private func setCommandsEnabled(_ enabled: Bool) {
        commands.playCommand.isEnabled = enabled
        commands.pauseCommand.isEnabled = enabled
        commands.togglePlayPauseCommand.isEnabled = enabled
        commands.nextTrackCommand.isEnabled = enabled
        commands.previousTrackCommand.isEnabled = enabled
        commands.changePlaybackPositionCommand.isEnabled = enabled
        // 系统「正在播放」在 skip 命令启用时会用「±10 秒」按钮替代上一首/下一首，
        // 这里显式关闭 skip，保留 ⏮ / ⏯ / ⏭
        commands.skipForwardCommand.isEnabled = false
        commands.skipBackwardCommand.isEnabled = false
        commands.likeCommand.isEnabled = enabled
        commands.dislikeCommand.isEnabled = enabled
        commands.changeRepeatModeCommand.isEnabled = enabled
        commands.changeShuffleModeCommand.isEnabled = enabled
    }

    // MARK: - 指令

    private func handlePlay() {
        guard player.currentTrack != nil else { return }
        if !player.isPlaying { player.togglePlay() }
    }

    private func handlePause() {
        if player.isPlaying { player.togglePlay() }
    }

    private func handleToggle() {
        guard player.currentTrack != nil || !player.queue.isEmpty else { return }
        player.togglePlay()
    }

    private func setFavorite(_ favorite: Bool) {
        guard let track = player.currentTrack else { return }
        track.isFavorite = favorite
        try? context.save()
        lastInfo = nil
        update(
            track: track,
            isPlaying: player.isPlaying,
            elapsed: player.currentTime,
            duration: player.duration
        )
    }

    // MARK: - 发布

    private func update(track: Track?, isPlaying: Bool, elapsed: Double, duration: Double) {
        guard isEnabled, let track else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            setCommandsEnabled(false)
            lastInfo = nil
            publishedTitle = nil
            return
        }

        let info = NowPlayingInfo(
            track: track,
            isPlaying: isPlaying,
            elapsed: elapsed,
            duration: duration,
            queueIndex: player.queueIndex,
            queueCount: player.queue.count
        )

        let needsPublish: Bool
        if let lastInfo {
            needsPublish = lastInfo.contentIdentifier != info.contentIdentifier
                || lastInfo.isPlaying != info.isPlaying
                || lastInfo.queueIndex != info.queueIndex
                || lastInfo.isFavorite != info.isFavorite
                || abs(lastInfo.elapsed - info.elapsed) >= 1.0
                || abs(lastInfo.duration - info.duration) > 0.5
        } else {
            needsPublish = true
        }
        guard needsPublish else { return }

        lastInfo = info
        publishedTitle = info.title

        var dictionary = info.metadata
        dictionary[MPMediaItemPropertyArtwork] = artwork(for: track)
        center.nowPlayingInfo = dictionary
        center.playbackState = isPlaying ? .playing : .paused
        commands.likeCommand.isActive = track.isFavorite
        commands.dislikeCommand.isActive = !track.isFavorite
        setCommandsEnabled(true)
        lastPublishedAt = .now
    }

    private func artwork(for track: Track) -> MPMediaItemArtwork? {
        if artworkTrackID == track.uid { return artwork }
        artworkTrackID = track.uid
        guard let data = track.artworkData,
              let image = NSImage(data: data),
              image.size.width > 0,
              image.size.height > 0 else {
            artwork = nil
            return nil
        }
        artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        return artwork
    }
}
