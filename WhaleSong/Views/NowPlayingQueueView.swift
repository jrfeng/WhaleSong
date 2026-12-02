import SwiftUI

/// 「播放」界面里的播放列表：外观参照系统 NavigationSplitView 侧栏（sidebar 列表样式 + 半透明底）
struct NowPlayingQueueView: View {
    @Environment(PlayerController.self) private var player
    @Binding var isPresented: Bool
    @State private var selectedQueueIDs: Set<UUID> = []

    var body: some View {
        VStack(spacing: 0) {
            header
            List(selection: $selectedQueueIDs) {
                ForEach(Array(player.queue.enumerated()), id: \.element.uid) { index, track in
                    NowPlayingQueueRow(index: index, track: track)
                }
                .onMove { source, destination in
                    player.moveQueueItems(from: source, to: destination)
                }
                .moveDisabled(player.isShuffled)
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
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.thinMaterial)

    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("播放列表")
                .font(.headline)
            Text("\(player.queue.count) 首")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            Button("清空", role: .destructive) { player.clearQueue() }
                .disabled(player.queue.isEmpty)
        }
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 6)
    }
}

/// 侧栏风格的一行：序号 / 当前曲目标记、标题、艺术家、时长
private struct NowPlayingQueueRow: View {
    @Environment(PlayerController.self) private var player
    let index: Int
    let track: Track

    private var isCurrent: Bool { player.queueIndex == index }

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
            Button("从播放列表移除") { player.removeFromQueue(at: index) }
        }
    }
}

#Preview("播放界面播放列表") {
    NowPlayingQueueView(isPresented: .constant(true))
        .previewEnvironment(currentTrack: true)
        .frame(width: 320, height: 480)
}
