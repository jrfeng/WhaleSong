import SwiftData
import SwiftUI

/// 「我的音乐 → 艺术家」：按艺术家聚合资料库曲目，点击进入该艺术家的曲目列表
struct ArtistBrowserView: View {
    @Query(sort: \Track.artist) private var tracks: [Track]
    @Environment(\.playbackOverlayVisible) private var playbackOverlayVisible
    let onOpenArtist: (String) -> Void

    private struct ArtistItem: Identifiable {
        let name: String
        let trackCount: Int
        var id: String { name }
    }

    private var artists: [ArtistItem] {
        Dictionary(grouping: tracks.filter { !$0.artist.isEmpty }, by: \.artist)
            .map { ArtistItem(name: $0.key, trackCount: $0.value.count) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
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
        .overlay {
            if artists.isEmpty {
                ContentUnavailableView {
                    Label("还没有艺术家", systemImage: "person")
                } description: {
                    Text("导入带艺术家标签的音乐后，这里会按艺术家聚合显示。")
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
