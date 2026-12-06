import SwiftUI

/// 底部播放条：封面、当前曲目、进度、传输控制、音量、播放队列
struct PlayerBarView: View {
    @Environment(PlayerController.self) private var player
    @Binding var showQueue: Bool
    @Binding var showNowPlaying: Bool

    /// 播放条可用宽度（右侧栏展开时会变窄，布局随之收紧）
    @State private var isCompact = false
    @State private var scrubTime: Double?

    /// 紧凑布局用滞回阈值：窄于 680 进入、宽于 740 退出，避免宽度连续变化时来回抖动
    private static let compactEnterWidth: CGFloat = 680
    private static let compactExitWidth: CGFloat = 740

    var body: some View {
        let horizontalPadding: CGFloat = isCompact ? 12 : 18
        let sideMin: CGFloat = isCompact ? 90 : 190

        return HStack(spacing: 0) {
            trackInfo
                .frame(minWidth: sideMin, maxWidth: .infinity, alignment: .leading)
            transportControls
                .layoutPriority(1)
            rightControls
                .frame(minWidth: sideMin, maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, 10)
        .modifier(GlassPanelSurface(cornerRadius: 22, interactive: false))
        .background {
            GeometryReader { proxy in
                Color.clear
                    .preference(key: PlayerBarWidthPreferenceKey.self, value: proxy.size.width)
            }
        }
        .onPreferenceChange(PlayerBarWidthPreferenceKey.self) { width in
            guard width > 0 else { return }
            if !isCompact, width < Self.compactEnterWidth {
                isCompact = true
            } else if isCompact, width > Self.compactExitWidth {
                isCompact = false
            }
        }
    }

    // MARK: - 曲目信息

    private var trackInfo: some View {
        HStack(spacing: isCompact ? 8 : 10) {
            Button {
                showNowPlaying = true
            } label: {
                ArtworkImage(data: player.currentTrack?.artworkData, size: 40, title: player.currentTrack?.artworkPlaceholderSeed ?? "")
            }
            .buttonStyle(.plain)
            .disabled(player.currentTrack == nil)
            .help("打开播放界面")
            .accessibilityLabel("打开播放界面")
            if player.isPreparingTrack {
                ProgressView()
                    .controlSize(.small)
                    .help("正在从 iCloud 下载")
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(player.currentTrack?.displayTitle ?? String(localized: "未在播放"))
                    .font(.callout)
                    .fontWeight(.medium)
                    .lineLimit(1)
                Text(player.currentTrack?.displayArtist ?? String(localized: "双击任意歌曲开始播放"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(minWidth: 0, maxWidth: isCompact ? 170 : 210, alignment: .leading)
    }

    /// 收藏当前曲目
    private var favoriteButton: some View {
        Button(action: player.toggleFavorite) {
            Image(systemName: isFavorite ? "heart.fill" : "heart")
                .font(.system(size: 16))
                .foregroundStyle(isFavorite ? AnyShapeStyle(.pink) : AnyShapeStyle(.secondary))
        }
        .buttonStyle(.borderless)
        .disabled(player.currentTrack == nil)
        .help(String(localized: isFavorite ? "取消收藏" : "收藏"))
    }

    private var isFavorite: Bool {
        player.currentTrack?.isFavorite == true
    }

    // MARK: - 传输控制

    private var transportControls: some View {
        VStack(spacing: 4) {
            HStack(spacing: isCompact ? 12 : 20) {
                Button(action: player.toggleShuffle) {
                    Image(systemName: "shuffle")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(player.isShuffled ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                }
                .buttonStyle(.borderless)
                .help("随机播放")

                Button(action: player.playPrevious) {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 19, weight: .medium))
                }
                .buttonStyle(.borderless)
                .help("上一首")

                Button(action: player.togglePlay) {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 30, weight: .medium))
                        .frame(minWidth: 36)
                }
                .buttonStyle(.borderless)
                .help("播放 / 暂停")

                Button(action: player.playNext) {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 19, weight: .medium))
                }
                .buttonStyle(.borderless)
                .help("下一首")

                Button(action: player.cycleRepeat) {
                    Image(systemName: player.repeatMode.symbol)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(player.repeatMode == .none ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                }
                .buttonStyle(.borderless)
                .help("循环模式")
            }

            progressBar
        }
        .frame(minWidth: 200, maxWidth: isCompact ? 380 : 470)
    }

    private var progressBar: some View {
        HStack(spacing: 8) {
            Text(TimeFormatting.string(scrubTime ?? player.currentTime))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: isCompact ? 36 : 44, alignment: .trailing)

            SeekSlider(
                currentTime: player.currentTime,
                duration: player.duration,
                scrubTime: $scrubTime,
                onSeek: { player.seek($0) }
            )
            .disabled(player.currentTrack == nil)

            Text(TimeFormatting.string(player.duration))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: isCompact ? 36 : 44, alignment: .leading)
        }
    }

    // MARK: - 右侧控件

    private var rightControls: some View {
        HStack(spacing: isCompact ? 10 : 16) {
            favoriteButton
            queueButton
            volumeControls
        }
    }

    // MARK: - 队列与音量

    private var queueButton: some View {
        Button {
            showQueue.toggle()
        } label: {
            Image(systemName: "list.bullet")
                .font(.system(size: 16))
        }
        .buttonStyle(.borderless)
        .help("播放列表（\(player.queue.count) 首）")
    }

    private var volumeControls: some View {
        HStack(spacing: 6) {
            Button(action: player.toggleMute) {
                Image(systemName: volumeSymbol)
                    .font(.system(size: 15))
            }
            .buttonStyle(.borderless)
            .help(String(localized: player.isMuted ? "取消静音" : "静音"))

            if !isCompact {
                Slider(
                    value: Binding(get: { player.volume }, set: { player.setVolume($0) }),
                    in: 0...1
                )
                .frame(width: 90)
            }
        }
    }

    private var volumeSymbol: String {
        if player.isMuted || player.volume == 0 { return "speaker.slash.fill" }
        if player.volume < 0.4 { return "speaker.fill" }
        return "speaker.wave.2.fill"
    }
}

// MARK: - 预览

#Preview("播放条") {
    PlayerBarView(showQueue: .constant(false), showNowPlaying: .constant(false))
        .previewEnvironment(currentTrack: true)
        .padding()
        .frame(width: 900)
}

/// 播放条宽度（用于在右侧栏展开时切换紧凑布局）
private struct PlayerBarWidthPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
