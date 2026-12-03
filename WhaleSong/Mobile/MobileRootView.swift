import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct MobileRootView: View {
    @Environment(PlayerController.self) private var player
    @Environment(MobileLibraryImporter.self) private var importer
    @Environment(\.modelContext) private var context
    @Query(sort: \Track.title) private var tracks: [Track]

    @State private var showImporter = false
    @State private var showNowPlaying = false

    var body: some View {
        NavigationStack {
            Group {
                if tracks.isEmpty {
                    ContentUnavailableView {
                        Label("资料库是空的", systemImage: "music.note")
                    } description: {
                        Text("从「文件」导入音频，开始建立资料库。")
                    } actions: {
                        Button("导入音乐") { showImporter = true }
                    }
                } else {
                    List {
                        ForEach(Array(tracks.enumerated()), id: \.element.uid) { index, track in
                            MobileTrackRow(track: track, isCurrent: player.currentTrack?.uid == track.uid)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    player.play(list: tracks, startAt: index)
                                }
                                .contextMenu {
                                    Button("播放") { player.play(list: tracks, startAt: index) }
                                    Button("下一首播放") { player.playNext(track) }
                                    Divider()
                                    Button("从资料库删除", role: .destructive) {
                                        delete([track])
                                    }
                                }
                        }
                        .onDelete(perform: deleteAt)
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("鲸歌")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showImporter = true
                    } label: {
                        Label("导入音乐", systemImage: "plus")
                    }
                    .disabled(importer.isImporting)
                }
            }
            .overlay {
                if importer.isImporting {
                    ProgressView("正在导入…")
                        .padding(20)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if player.currentTrack != nil {
                    MobilePlayerBar(showNowPlaying: $showNowPlaying)
                }
            }
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [.audio],
                allowsMultipleSelection: true
            ) { result in
                guard case .success(let urls) = result else { return }
                Task { await importer.importFiles(urls) }
            }
            .alert("导入失败", isPresented: Binding(
                get: { importer.lastError != nil },
                set: { if !$0 { importer.lastError = nil } }
            )) {
                Button("好") { importer.lastError = nil }
            } message: {
                Text(importer.lastError ?? "")
            }
            .sheet(isPresented: $showNowPlaying) {
                MobileNowPlayingView()
                    .environment(player)
            }
        }
    }

    private func deleteAt(_ offsets: IndexSet) {
        delete(offsets.map { tracks[$0] })
    }

    private func delete(_ targets: [Track]) {
        let ids = Set(targets.map(\.uid))
        LibraryActions.deleteTracks(targets, context: context)
        player.dropTracks(withIDs: ids)
    }
}
