import SwiftData
import SwiftUI

/// 「我的音乐 → 专辑」：按专辑聚合资料库曲目，点封面进入该专辑的曲目列表
struct AlbumBrowserView: View {
    @Environment(\.playbackOverlayVisible) private var playbackOverlayVisible
    @Environment(\.playerBarHeight) private var playerBarHeight
    @Environment(\.modelContext) private var modelContext
    @Environment(LibraryImporter.self) private var importer
    let onOpenAlbum: (String) -> Void

    @State private var search = ""
    @AppStorage("browser.albums.ascending") private var ascending = true
    @State private var summaries: [AlbumSummary] = []
    @State private var isLoading = true

    private struct AlbumItem: Identifiable {
        let name: String
        let artist: String
        let artworkData: Data?
        var id: String { name }
    }

    private var allAlbums: [AlbumItem] {
        summaries
            .map { AlbumItem(name: $0.name, artist: $0.artist, artworkData: $0.artworkData) }
            .sorted {
                let order = $0.name.localizedStandardCompare($1.name)
                return ascending ? order == .orderedAscending : order == .orderedDescending
            }
    }

    private var albums: [AlbumItem] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return allAlbums }
        return allAlbums.filter {
            $0.name.localizedCaseInsensitiveContains(query)
                || $0.artist.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            SearchFieldBar(text: $search, prompt: "搜索专辑")
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 20)], alignment: .leading, spacing: 20) {
                    ForEach(albums) { album in
                        Button {
                            onOpenAlbum(album.name)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                ArtworkImage(data: album.artworkData, size: 150, title: album.name)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text(album.name)
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                                Text(album.artist)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                        .help("查看专辑「\(album.name)」")
                    }
                }
                .padding(24)
                // 悬浮播放条会盖住内容，给最后一行留出可滚动的空白。
                .padding(.bottom, playerBarHeight + 12)
            }
        }
        .navigationTitle(playbackOverlayVisible ? Text(verbatim: "") : Text(verbatim: String(localized: "sidebar.albums")))
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Menu {
                    Toggle("升序排列", isOn: Binding(
                        get: { ascending },
                        set: { if $0 { ascending = true } }
                    ))
                    Toggle("降序排列", isOn: Binding(
                        get: { !ascending },
                        set: { if $0 { ascending = false } }
                    ))
                } label: {
                    Label("排序", systemImage: "arrow.up.arrow.down")
                }
                .help("排序：\(ascending ? String(localized: "升序排列") : String(localized: "降序排列"))")
            }
        }
        .task { await loadAlbums() }
        .onChange(of: importer.isImporting) { _, importing in
            if !importing { Task { await loadAlbums() } }
        }
        .overlay {
            if isLoading {
                ProgressView()
            } else if albums.isEmpty {
                if allAlbums.isEmpty {
                    ContentUnavailableView {
                        Label("还没有专辑", systemImage: "square.stack")
                    } description: {
                        Text("导入带专辑标签的音乐后，这里会按专辑聚合显示。")
                    }
                } else {
                    ContentUnavailableView.search(text: search)
                }
            }
        }
    }

    @MainActor
    private func loadAlbums() async {
        isLoading = true
        let loader = AlbumSummaryLoader(modelContainer: modelContext.container)
        summaries = (try? await loader.load()) ?? []
        isLoading = false
    }
}

#Preview("专辑") {
    AlbumBrowserView(onOpenAlbum: { _ in })
        .previewEnvironment()
        .frame(width: 900, height: 600)
}


private struct AlbumSummary: Sendable {
    let name: String
    let artist: String
    let artworkData: Data?
}

@ModelActor
private actor AlbumSummaryLoader {
    func load() throws -> [AlbumSummary] {
        var descriptor = FetchDescriptor<Track>()
        descriptor.propertiesToFetch = [\.uid, \.album, \.artist, \.artworkData]
        let tracks = try modelContext.fetch(descriptor)
        let grouped = Dictionary(grouping: tracks.filter { !$0.album.isEmpty }, by: \.album)
        return grouped.map { name, tracks in
            let artists = Set(tracks.map(\.artist).filter { !$0.isEmpty })
            return AlbumSummary(
                name: name,
                artist: artists.count == 1
                    ? (artists.first ?? String(localized: "未知艺术家"))
                    : String(localized: "多位艺术家"),
                artworkData: tracks.first(where: { $0.artworkData != nil })?.artworkData
            )
        }
    }
}
