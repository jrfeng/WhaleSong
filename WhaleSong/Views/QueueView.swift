import SwiftData
import SwiftUI

/// 播放列表（右侧栏内容）
struct QueueView: View {
    @Environment(PlayerController.self) private var player
    @Binding var isPresented: Bool
    @State private var searchText = ""

    var body: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                header(proxy)
                QueueSearchField(text: $searchText)
                Divider()
                Group {
                    if player.queue.isEmpty {
                        emptyState
                    } else if filteredQueue.isEmpty {
                        noSearchResults
                    } else {
                        queueList
                    }
                }
                .overlay(alignment: .leading) {
                    Button {
                        isPresented = false
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 18, height: 52)
                            .modifier(GlassPanelSurface(cornerRadius: 9, interactive: true))
                    }
                    .buttonStyle(.plain)
                    .help("收起播放列表")
                    .accessibilityLabel("收起播放列表")
                    .padding(.leading, 4)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .underPageBackgroundColor))
        .onChange(of: isPresented) { _, presented in
            if !presented { searchText = "" }
        }
    }

    private func header(_ proxy: ScrollViewProxy) -> some View {
        HStack(spacing: 8) {
            Text("播放列表")
                .font(.headline)
            Text(searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                 ? "\(player.queue.count) 首"
                 : "\(filteredQueue.count) / \(player.queue.count) 首")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            Button("定位") { scrollToCurrent(proxy) }
                .disabled(player.currentTrack == nil || player.queue.isEmpty)
                .help("定位到正在播放")
            Button("清空", role: .destructive) { player.clearQueue() }
                .disabled(player.queue.isEmpty)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var filteredQueue: [(index: Int, track: Track)] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            return Array(player.queue.enumerated()).map { (index: $0.offset, track: $0.element) }
        }
        return player.queue.enumerated().compactMap { index, track in
            let matches = track.displayTitle.localizedCaseInsensitiveContains(query)
                || track.displayArtist.localizedCaseInsensitiveContains(query)
                || track.displayAlbum.localizedCaseInsensitiveContains(query)
            return matches ? (index: index, track: track) : nil
        }
    }

    private var noSearchResults: some View {
        ContentUnavailableView.search(text: searchText)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func scrollToCurrent(_ proxy: ScrollViewProxy) {
        guard let uid = player.currentTrack?.uid,
              filteredQueue.contains(where: { $0.track.uid == uid }) else { return }
        proxy.scrollTo(uid, anchor: .center)
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("播放列表为空", systemImage: "list.bullet")
        } description: {
            Text("双击歌曲开始播放后，当前列表会出现在这里。")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var queueList: some View {
        List {
            if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ForEach(Array(player.queue.enumerated()), id: \.element.uid) { index, track in
                    queueRow(index: index, track: track)
                }
                .onMove { source, destination in
                    player.moveQueueItems(from: source, to: destination)
                }
            } else {
                ForEach(filteredQueue, id: \.track.uid) { item in
                    queueRow(index: item.index, track: item.track)
                }
            }
            ListBottomSpacer()
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private func queueRow(index: Int, track: Track) -> some View {
        QueueRowView(index: index, track: track) {
            player.play(list: player.queue, startAt: index)
        }
        .id(track.uid)
        .listRowInsets(EdgeInsets(top: 6, leading: 18, bottom: 6, trailing: 6))
    }
}

/// 播放列表中的一行
private struct QueueRowView: View {
    @Environment(PlayerController.self) private var player
    @Environment(FileInfoSelection.self) private var fileInfoSelection
    @Environment(\.openWindow) private var openWindow
    let index: Int
    let track: Track
    let onPlay: () -> Void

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
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if isCurrent {
                MiniEqualizerView(isActive: player.isPlaying)
                    .padding(.trailing, 4)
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
            onPlay()
        }
        .contextMenu {
            Button("播放") { onPlay() }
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

/// 播放列表曲目右键的「加入歌单」子菜单，歌单顺序与侧栏一致。
struct QueueAddToPlaylistMenu: View {
    @Query private var playlists: [Playlist]
    @Environment(\.modelContext) private var context
    let track: Track

    private var sortedPlaylists: [Playlist] {
        playlists.sorted { lhs, rhs in
            if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
            return lhs.createdAt < rhs.createdAt
        }
    }

    var body: some View {
        Menu("加入歌单") {
            ForEach(sortedPlaylists) { playlist in
                Button(playlist.name) {
                    LibraryActions.addToPlaylist(
                        trackIDs: [track.uid],
                        playlist: playlist,
                        context: context
                    )
                }
            }
        }
        .disabled(sortedPlaylists.isEmpty)
    }
}

#Preview("播放列表") {
    QueueView(isPresented: .constant(true))
        .previewEnvironment(currentTrack: true)
        .frame(width: 320, height: 480)
}
