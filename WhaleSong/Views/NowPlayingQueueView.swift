import SwiftUI

/// 「播放」界面里的播放列表：侧栏外观 + List 原生拖拽排序（整行拖动、系统插入指示线）
struct NowPlayingQueueView: View {
    @Environment(PlayerController.self) private var player
    @Binding var isPresented: Bool

    var body: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                header(proxy)
                List {
                ForEach(Array(player.queue.enumerated()), id: \.element.uid) { index, track in
                    NowPlayingQueueRow(index: index, track: track)
                        .id(track.uid)
                }
                    .onMove { source, destination in
                        player.moveQueueItems(from: source, to: destination)
                    }
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
                .overlay {
                    if player.queue.isEmpty {
                        ContentUnavailableView {
                            Label("播放列表为空", systemImage: "list.bullet")
                        } description: {
                            Text("双击歌曲开始播放后，当前列表会出现在这里。")
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.thinMaterial)
    }

    private func scrollToCurrent(_ proxy: ScrollViewProxy) {
        guard let uid = player.currentTrack?.uid,
              player.queue.contains(where: { $0.uid == uid }) else { return }
        proxy.scrollTo(uid, anchor: .center)
    }

    private func header(_ proxy: ScrollViewProxy) -> some View {
        HStack(spacing: 8) {
            Text("播放列表").font(.headline)
            Text("\(player.queue.count) 首").font(.subheadline).foregroundStyle(.secondary)
            Spacer()
            Button("定位") { scrollToCurrent(proxy) }
                .disabled(player.currentTrack == nil || player.queue.isEmpty)
                .buttonStyle(.borderedProminent)
                .help("定位到正在播放")
            Button("清空", role: .destructive) { player.clearQueue() }
                .disabled(player.queue.isEmpty)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 6)
    }
}

private struct NowPlayingQueueRow: View {
    @Environment(PlayerController.self) private var player
    @Environment(FileInfoSelection.self) private var fileInfoSelection
    @Environment(\.openWindow) private var openWindow
    let index: Int
    let track: Track

    private var isCurrent: Bool { player.currentTrack?.uid == track.uid }

    var body: some View {
        HStack(spacing: 8) {
            ArtworkImage(data: track.artworkData, size: 28, title: track.artworkPlaceholderSeed)
                .overlay(alignment: .bottomTrailing) {
                    if isCurrent {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.tint)
                            .padding(2)
                            .background(.regularMaterial, in: Circle())
                            .offset(x: 3, y: 3)
                    }
                }
            VStack(alignment: .leading, spacing: 1) {
                Text(track.displayTitle)
                    .fontWeight(isCurrent ? .semibold : .regular)
                    .foregroundStyle(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                    .lineLimit(1)
                Text(track.displayArtist)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            if isCurrent {
                MiniEqualizerView(isActive: player.isPlaying)
                    .padding(.trailing, 8)
            }
            if track.isMissing {
                Image(systemName: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .help("文件丢失")
                    .accessibilityLabel("文件丢失")
            }
            Text(track.durationText)
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .contentShape(.rect)
        .onTapGesture(count: 2) {
            player.play(list: player.queue, startAt: index)
        }
        .contextMenu {
            Button("播放") { player.play(list: player.queue, startAt: index) }
            Button("下一首播放") { player.playNext(track) }
            QueueAddToPlaylistMenu(track: track)
            Divider()
            Button("显示文件信息") {
                fileInfoSelection.trackID = track.uid
                openWindow(id: "fileInfo")
            }
            Button("从播放列表移除") { player.removeFromQueue(at: index) }
        }
    }
}

#Preview("播放界面播放列表") {
    NowPlayingQueueView(isPresented: .constant(true))
        .previewEnvironment(currentTrack: true)
        .frame(width: 320, height: 480)
}
