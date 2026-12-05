import SwiftData
import SwiftUI

/// 「我的音乐 → 艺术家」：按艺术家聚合资料库曲目，点击进入该艺术家的曲目列表
struct ArtistBrowserView: View {
    @Environment(\.playbackOverlayVisible) private var playbackOverlayVisible
    @Environment(\.modelContext) private var modelContext
    @Environment(LibraryImporter.self) private var importer
    let onOpenArtist: (String) -> Void

    @State private var search = ""
    @AppStorage("browser.artists.ascending") private var ascending = true
    @State private var summaries: [ArtistSummary] = []
    @State private var isLoading = true

    private struct ArtistItem: Identifiable {
        let name: String
        let trackCount: Int
        var id: String { name }
    }

    private var allArtists: [ArtistItem] {
        summaries
            .map { ArtistItem(name: $0.name, trackCount: $0.trackCount) }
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
        VStack(spacing: 0) {
            SearchFieldBar(text: $search, prompt: "搜索艺术家")
            List {
                ForEach(artists) { artist in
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
                ListBottomSpacer()
            }
        }
        .listStyle(.inset)
        .navigationTitle(playbackOverlayVisible ? Text(verbatim: "") : Text(verbatim: String(localized: "sidebar.artists")))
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
        .task { await loadArtists() }
        .onChange(of: importer.isImporting) { _, importing in
            if !importing { Task { await loadArtists() } }
        }
        .overlay {
            if isLoading {
                ProgressView()
            } else if artists.isEmpty {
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

    @MainActor
    private func loadArtists() async {
        isLoading = true
        let loader = ArtistSummaryLoader(modelContainer: modelContext.container)
        summaries = (try? await loader.load()) ?? []
        isLoading = false
    }
}

#Preview("艺术家") {
    ArtistBrowserView(onOpenArtist: { _ in })
        .previewEnvironment()
        .frame(width: 900, height: 600)
}


private struct ArtistSummary: Sendable {
    let name: String
    let trackCount: Int
}

@ModelActor
private actor ArtistSummaryLoader {
    func load() throws -> [ArtistSummary] {
        var descriptor = FetchDescriptor<Track>()
        descriptor.propertiesToFetch = [\.uid, \.artist]
        let tracks = try modelContext.fetch(descriptor)
        return Dictionary(grouping: tracks.filter { !$0.artist.isEmpty }, by: \.artist)
            .map { ArtistSummary(name: $0.key, trackCount: $0.value.count) }
    }
}
