import SwiftData
import SwiftUI

/// 「我的音乐 → 艺术家」：按艺术家聚合资料库曲目，点击进入该艺术家的曲目列表
struct ArtistBrowserView: View {
    @Query private var tracks: [Track]
    @Environment(\.playbackOverlayVisible) private var playbackOverlayVisible
    let onOpenArtist: (String) -> Void

    @State private var search = ""
    @AppStorage("browser.artists.ascending") private var ascending = true

    init(onOpenArtist: @escaping (String) -> Void) {
        self.onOpenArtist = onOpenArtist
        var descriptor = FetchDescriptor<Track>(
            sortBy: [SortDescriptor(\Track.artist)]
        )
        descriptor.propertiesToFetch = [\.uid, \.artist]
        _tracks = Query(descriptor)
    }

    private struct ArtistItem: Identifiable {
        let name: String
        let trackCount: Int
        var id: String { name }
    }

    private var allArtists: [ArtistItem] {
        Dictionary(grouping: tracks.filter { !$0.artist.isEmpty }, by: \.artist)
            .map { ArtistItem(name: $0.key, trackCount: $0.value.count) }
            .sorted {
                let order = $0.name.localizedStandardCompare($1.name)
                return ascending ? order == .orderedAscending : order == .orderedDescending
            }
    }

    private var artists: [ArtistItem] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return allArtists }
        return allArtists.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        List(artists) { artist in
            Button {
                onOpenArtist(artist.name)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "person.crop.circle")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                    Text(artist.name)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text("\(artist.trackCount) 首")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("查看艺术家「\(artist.name)」")
        }
        .listStyle(.inset)
        .navigationTitle(playbackOverlayVisible ? Text(verbatim: "") : Text(verbatim: String(localized: "sidebar.artists")))
        .searchable(text: $search, placement: .toolbar, prompt: "搜索艺术家")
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
        .overlay {
            if artists.isEmpty {
                if allArtists.isEmpty {
                    ContentUnavailableView {
                        Label("还没有艺术家", systemImage: "person")
                    } description: {
                        Text("导入带艺术家标签的音乐后，这里会按艺术家聚合显示。")
                    }
                } else {
                    ContentUnavailableView.search(text: search)
                }
            }
        }
    }
}

#Preview("艺术家") {
    ArtistBrowserView(onOpenArtist: { _ in })
        .previewEnvironment()
        .frame(width: 900, height: 600)
}
