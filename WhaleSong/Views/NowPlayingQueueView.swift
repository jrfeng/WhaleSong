import SwiftUI

/// 「播放」界面里的播放列表：外观参照系统 NavigationSplitView 侧栏（sidebar 列表样式 + 半透明底）
struct NowPlayingQueueView: View {
    @Environment(PlayerController.self) private var player
    @Binding var isPresented: Bool
    @State private var draggingTrackID: UUID?
    @State private var insertionIndex: Int?
    @State private var dropBelow = false

    private let rowHeight: CGFloat = 40

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(player.queue.enumerated()), id: \.element.uid) { index, track in
                        NowPlayingQueueRow(
                            index: index,
                            track: track,
                            onDragChanged: { translation in
                                guard let from = player.queue.firstIndex(where: { $0.uid == track.uid }) else { return }
                                draggingTrackID = track.uid
                                let steps = Int((translation / rowHeight).rounded())
                                let target = min(max(from + steps, 0), player.queue.count - 1)
                                insertionIndex = target
                                dropBelow = target > from
                            },
                            onDragEnded: { _ in
                                defer {
                                    draggingTrackID = nil
                                    insertionIndex = nil
                                    dropBelow = false
                                }
                                guard let from = player.queue.firstIndex(where: { $0.uid == track.uid }),
                                      let target = insertionIndex,
                                      target != from else { return }
                                player.moveQueueItems(
                                    from: IndexSet(integer: from),
                                    to: target > from ? target + 1 : target
                                )
                            }
                        )
                            .frame(height: rowHeight)
                            .background {
                                if draggingTrackID == track.uid {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(.tint.opacity(0.12))
                                }
                            }
                            .overlay(alignment: .top) {
                                if insertionIndex == index, !dropBelow {
                                    dropLine
                                }
                            }
                            .overlay(alignment: .bottom) {
                                if insertionIndex == index, dropBelow {
                                    dropLine
                                }
                            }
                            .contentShape(.rect)
                            .zIndex(draggingTrackID == track.uid ? 1 : 0)
                    }
                }
                .padding(.horizontal, 8)
            }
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

    private var dropLine: some View {
        Capsule()
            .fill(.tint)
            .frame(height: 2)
            .padding(.horizontal, 4)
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
    var onDragChanged: (CGFloat) -> Void = { _ in }
    var onDragEnded: (CGFloat) -> Void = { _ in }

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

            Image(systemName: "line.3.horizontal")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.tertiary)
                .padding(.leading, 2)
                .padding(.vertical, 6)
                .padding(.trailing, 4)
                .contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 1)
                        .onChanged { onDragChanged($0.translation.height) }
                        .onEnded { onDragEnded($0.translation.height) }
                )
                .help("拖动调整顺序")
                .accessibilityLabel("拖动排序")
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
