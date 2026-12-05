import AppKit
import SwiftData
import SwiftUI

/// 曲目列表：搜索、排序、多选、双击播放、右键菜单
struct TrackListView: View {
    let selection: SidebarSelection
    var onOpenPlaylist: (UUID) -> Void = { _ in }
    var onBack: (() -> Void)?

    @Query private var tracks: [Track]
    @Query private var playlists: [Playlist]
    @Query private var folders: [LibraryFolder]

    @Environment(\.modelContext) private var context
    @Environment(\.playbackOverlayVisible) private var playbackOverlayVisible
    @Environment(PlayerController.self) private var player
    @Environment(LibraryImporter.self) private var importer
    @Environment(FileInfoSelection.self) private var fileInfoSelection
    @Environment(\.openWindow) private var openWindow

    @State private var search = ""
    @State private var searchInput = ""
    @State private var searchTask: Task<Void, Never>?
    @State private var sortKey: TrackSortKey = .title
    @State private var ascending = true
    /// 歌单默认按 `trackIDs` 的手动顺序展示，选择其它排序后关闭
    @State private var usesPlaylistOrder = false
    @State private var selectedIDs: Set<UUID> = []
    @State private var showDeleteConfirm = false
    @State private var contextDeleteTargets: [Track] = []
    @State private var showNewPlaylistFromSelection = false
    @State private var newPlaylistName = ""
    @State private var repairMessage: String?

    init(
        selection: SidebarSelection,
        onOpenPlaylist: @escaping (UUID) -> Void = { _ in },
        onBack: (() -> Void)? = nil
    ) {
        self.selection = selection
        self.onOpenPlaylist = onOpenPlaylist
        self.onBack = onBack
        switch selection {
        case .album(let name):
            _tracks = Query(Self.trackQueryDescriptor(
                #Predicate<Track> { $0.album == name }
            ))
        case .artist(let name):
            _tracks = Query(Self.trackQueryDescriptor(
                #Predicate<Track> { $0.artist == name }
            ))
        case .library(.favorites):
            _tracks = Query(Self.trackQueryDescriptor(
                #Predicate<Track> { $0.isFavorite }
            ))
        case .library(.recent):
            let cutoff = LibraryFilter.recentCutoff
            _tracks = Query(Self.trackQueryDescriptor(
                #Predicate<Track> { $0.addedAt > cutoff }
            ))
        case .library(.mostPlayed):
            _tracks = Query(Self.trackQueryDescriptor(
                #Predicate<Track> { $0.playCount > 0 }
            ))
        case .folder(let folderID):
            _tracks = Query(Self.trackQueryDescriptor(
                #Predicate<Track> { $0.folder?.uid == folderID }
            ))
        default:
            _tracks = Query(Self.trackQueryDescriptor())
        }
        _playlists = Query(sort: \Playlist.name)
        _folders = Query(sort: \LibraryFolder.name)
        if case .playlist = selection {
            _usesPlaylistOrder = State(initialValue: true)
        }
        if case .library(.mostPlayed) = selection {
            _sortKey = State(initialValue: .playCount)
            _ascending = State(initialValue: false)
        }
        if case .library(.recent) = selection {
            _sortKey = State(initialValue: .addedAt)
            _ascending = State(initialValue: false)
        }
    }

    // MARK: - 数据

    /// 列表只加载展示和交互需要的字段；封面等大字段按行懒加载。
    private static func trackQueryDescriptor(
        _ predicate: Predicate<Track>? = nil
    ) -> FetchDescriptor<Track> {
        var descriptor = FetchDescriptor<Track>(
            predicate: predicate,
            sortBy: [SortDescriptor(\Track.addedAt)]
        )
        descriptor.propertiesToFetch = [
            \.uid, \.title, \.artist, \.album, \.duration,
            \.filePath, \.isFavorite, \.playCount, \.addedAt,
            \.isMissing, \.fileFormat
        ]
        return descriptor
    }

    private var baseTracks: [Track] {
        switch selection {
        case .library(.favorites), .library(.recent), .library(.mostPlayed), .album, .artist, .folder:
            // @Query 已经按当前页面过滤，无需再遍历。
            return tracks
        case .library(let filter):
            return tracks.filter { filter.matches($0) }
        case .playlist(let playlistID):
            guard let playlist = playlists.first(where: { $0.uid == playlistID }) else { return [] }
            let byID = Dictionary(uniqueKeysWithValues: tracks.map { ($0.uid, $0) })
            return playlist.trackIDs.compactMap { byID[$0] }
        }
    }

    /// 与侧栏一致：sortOrder 优先，旧数据用 createdAt 兜底。
    private var sortedPlaylists: [Playlist] {
        playlists.sorted { lhs, rhs in
            if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
            return lhs.createdAt < rhs.createdAt
        }
    }

    private var searchQuery: String {
        search.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isSearching: Bool { !searchQuery.isEmpty }

    private var visibleTracks: [Track] {
        let trimmed = search.trimmingCharacters(in: .whitespacesAndNewlines)
        var result = baseTracks
        if !trimmed.isEmpty {
            let needle = trimmed.lowercased()
            result = result.filter {
                $0.title.lowercased().contains(needle)
                || $0.artist.lowercased().contains(needle)
                || $0.album.lowercased().contains(needle)
                || $0.fileName.lowercased().contains(needle)
            }
        }
        if usesPlaylistOrder, currentPlaylist != nil {
            return result
        }
        result.sort { effectiveSortKey.isOrderedBefore($0, $1, ascending: ascending) }
        return result
    }

    /// 只有在歌单、手动顺序且没有搜索时才允许拖拽
    private var canReorderPlaylist: Bool {
        currentPlaylist != nil
            && usesPlaylistOrder
            && search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var isMostPlayed: Bool {
        if case .library(.mostPlayed) = selection { return true }
        return false
    }

    private var isRecentlyAdded: Bool {
        if case .library(.recent) = selection { return true }
        return false
    }

    private var effectiveSortKey: TrackSortKey {
        if isMostPlayed { return .playCount }
        if isRecentlyAdded { return .addedAt }
        return sortKey
    }

    private var showsPlayCount: Bool { isMostPlayed }

    private var selectedTracks: [Track] {
        visibleTracks.filter { selectedIDs.contains($0.uid) }
    }

    private var headerTitle: String {
        switch selection {
        case .library(let filter): filter.label
        case .album(let name): name
        case .artist(let name): name
        case .playlist(let id): playlists.first(where: { $0.uid == id })?.name ?? String(localized: "歌单")
        case .folder(let id): folders.first(where: { $0.uid == id })?.name ?? String(localized: "文件夹")
        }
    }

    private var offlineFolder: LibraryFolder? {
        guard case .folder(let id) = selection,
              let folder = folders.first(where: { $0.uid == id }),
              folder.isNetworkVolume,
              !folder.isVolumeMounted else { return nil }
        return folder
    }

    private func offlineBanner(_ folder: LibraryFolder) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "network.slash")
            Text("「\(folder.name)」所在的卷未挂载，暂时无法访问")
            Spacer()
            Button("重新检查") { importer.resolveVolumes() }
                .buttonStyle(.borderless)
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.12))
    }

    private var currentPlaylist: Playlist? {
        if case .playlist(let id) = selection { playlists.first(where: { $0.uid == id }) }
        else { nil }
    }

    // MARK: - 布局

    var body: some View {
        let visible = visibleTracks
        VStack(spacing: 0) {
            if let folder = offlineFolder {
                offlineBanner(folder)
            }
            Group {
                if visible.isEmpty {
                    emptyView
                } else {
                    trackList(visible)
                }
            }
        }
        .navigationTitle(playbackOverlayVisible ? Text(verbatim: "") : Text(headerTitle))
        .navigationSubtitle(
            playbackOverlayVisible
                ? Text(verbatim: "")
                : Text("\(visible.count) 首") + Text(" · ") + Text("已选 \(selectedIDs.count)")
        )
        .searchable(text: $searchInput, placement: .toolbar, prompt: "搜索标题 / 艺术家 / 专辑")
        .onChange(of: searchInput) { _, value in
            searchTask?.cancel()
            searchTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 180_000_000)
                guard !Task.isCancelled else { return }
                search = value
            }
        }
        .onDisappear {
            searchTask?.cancel()
            searchTask = nil
        }
        .toolbar { toolbarContent(visible) }
        .alert("从资料库删除 \(selectedIDs.count) 首曲目？", isPresented: $showDeleteConfirm) {
            Button("删除记录", role: .destructive) { deleteSelected() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只会删除资料库中的记录与歌单里的引用，磁盘上的音频文件不会被删除。")
        }
        .alert("从资料库删除 \(contextDeleteTargets.count) 首曲目？", isPresented: Binding(
            get: { !contextDeleteTargets.isEmpty },
            set: { if !$0 { contextDeleteTargets = [] } }
        )) {
            Button("删除记录", role: .destructive) { deleteContextTargets() }
            Button("取消", role: .cancel) { contextDeleteTargets = [] }
        } message: {
            Text("只会删除资料库中的记录与歌单里的引用，磁盘上的音频文件不会被删除。")
        }
        .onAppear { loadSortPreference() }
        .onChange(of: selection) { _, _ in loadSortPreference() }
        .onChange(of: visible.map(\.uid)) { _, ids in
            // 扫描/重扫后列表会增删行；清掉已经不在当前列表里的幽灵选中项。
            let visible = Set(ids)
            let kept = selectedIDs.intersection(visible)
            if kept != selectedIDs { selectedIDs = kept }
        }
        .alert("新建歌单", isPresented: $showNewPlaylistFromSelection) {
            TextField("歌单名称", text: $newPlaylistName)
            Button("创建") { createPlaylistFromAlertWithSelection() }
                .disabled(newPlaylistNameTaken)
            Button("取消", role: .cancel) { newPlaylistName = "" }
        }
        .alert("修复歌曲元数据", isPresented: Binding(
            get: { repairMessage != nil },
            set: { if !$0 { repairMessage = nil } }
        )) {
            Button("好") { repairMessage = nil }
        } message: {
            Text(repairMessage ?? "")
        }
    }

    private func repairResultMessage(_ count: Int) -> String {
        count > 0
            ? String(localized: "已修复 \(count) 首歌曲的元数据。")
            : String(localized: "没有发现可修复的乱码。")
    }

    // MARK: - 操作

    private func playAll() {
        player.play(list: visibleTracks, startAt: 0)
    }

    private func shuffleAll() {
        var shuffled = visibleTracks
        shuffled.shuffle()
        player.play(list: shuffled, startAt: 0)
    }

    private func favoriteSelected() {
        for track in selectedTracks { track.isFavorite = true }
        try? context.save()
    }

    private func removeSelectedFromPlaylist() {
        guard let playlist = currentPlaylist else { return }
        LibraryActions.removeFromPlaylist(trackIDs: Array(selectedIDs), playlist: playlist, context: context)
        selectedIDs = []
    }

    private func trackList(_ tracks: [Track]) -> some View {
        List(selection: $selectedIDs) {
            ForEach(tracks, id: \.uid) { track in
                TrackRowView(track: track, showsPlayCount: showsPlayCount)
                    .tag(track.uid)
                    .onTapGesture(count: 2) {
                        guard let index = tracks.firstIndex(where: { $0.uid == track.uid }) else { return }
                        player.play(list: tracks, startAt: index)
                    }
                    .contextMenu {
                        Button("播放") {
                            guard let index = tracks.firstIndex(where: { $0.uid == track.uid }) else { return }
                            player.play(list: tracks, startAt: index)
                        }
                        .disabled(!isMenuEnabled(TrackMenuCapabilities.single, for: track))
                        Button("下一首播放") { player.playNext(track) }
                            .disabled(!isMenuEnabled(TrackMenuCapabilities.single, for: track))
                        Button("播放选中歌曲") {
                            player.play(list: playableContextTargets(for: track), startAt: 0)
                        }
                        .disabled(
                            !isMenuEnabled(TrackMenuCapabilities.multiMissing, for: track)
                                || playableContextTargets(for: track).isEmpty
                        )
                        Menu("加入歌单") {
                            let targets = contextTargets(for: track)
                            ForEach(sortedPlaylists) { playlist in
                                Button(playlist.name) { addToPlaylist(playlist, tracks: targets) }
                            }
                            Button("新建歌单…") {
                                if !selectedIDs.contains(track.uid) {
                                    selectedIDs = [track.uid]
                                }
                                showNewPlaylistFromSelection = true
                            }
                        }
                        .disabled(!isMenuEnabled(TrackMenuCapabilities.multiMissing, for: track))
                        Button(track.isFavorite ? "取消收藏" : "收藏") {
                            let targets = contextTargets(for: track)
                            let shouldFavorite = !track.isFavorite
                            for target in targets { target.isFavorite = shouldFavorite }
                            try? context.save()
                        }
                        .disabled(!isMenuEnabled(TrackMenuCapabilities.multiMissing, for: track))
                        Button("修复歌曲元数据", systemImage: "text.badge.checkmark") {
                            let targets = selectedIDs.contains(track.uid) && selectedIDs.count > 1
                                ? selectedTracks
                                : [track]
                            repairMessage = repairResultMessage(
                                LibraryActions.repairMetadata(targets, context: context)
                            )
                        }
                        .disabled(!isMenuEnabled(TrackMenuCapabilities.multi, for: track))
                        Divider()
                        Button("显示文件信息") {
                            fileInfoSelection.trackID = track.uid
                            openWindow(id: "fileInfo")
                        }
                        .disabled(!isMenuEnabled(TrackMenuCapabilities.singleMissing, for: track))
                        Button("在访达中显示") {
                            NSWorkspace.shared.selectFile(track.filePath, inFileViewerRootedAtPath: "")
                        }
                        .disabled(!isMenuEnabled(TrackMenuCapabilities.single, for: track))
                        if currentPlaylist != nil {
                            Button("从当前歌单移除") {
                                guard let playlist = currentPlaylist else { return }
                                LibraryActions.removeFromPlaylist(trackIDs: [track.uid], playlist: playlist, context: context)
                            }
                            .disabled(!isMenuEnabled(TrackMenuCapabilities.singleMissing, for: track))
                        }
                        Divider()
                        Button("从资料库删除", role: .destructive) {
                            contextDeleteTargets = contextTargets(for: track)
                        }
                        .disabled(!isMenuEnabled(TrackMenuCapabilities.multiMissing, for: track))
                    }
            }
            .onMove(perform: movePlaylistTracks)
            .moveDisabled(!canReorderPlaylist)
            ListBottomSpacer()
        }
    }

    private func movePlaylistTracks(from source: IndexSet, to destination: Int) {
        guard let playlist = currentPlaylist, canReorderPlaylist else { return }
        LibraryActions.reorderPlaylistTracks(
            playlist,
            visibleIDs: visibleTracks.map(\.uid),
            from: source,
            to: destination
        )
        try? context.save()
    }

    @ViewBuilder
    private var emptyView: some View {
        if isSearching {
            EmptyStateView(
                title: "没有找到结果",
                message: "没有与「\(searchQuery)」匹配的歌曲。",
                symbol: "magnifyingglass",
                actionLabel: nil
            )
        } else {
            switch selection {
        case .library(.favorites):
            EmptyStateView(
                title: "还没有收藏",
                message: "在曲目上右键选择「收藏」，或用工具栏「更多」里的「收藏选中歌曲」。",
                symbol: "heart",
                actionLabel: nil
            )
        case .library(.mostPlayed):
            EmptyStateView(
                title: "还没有播放记录",
                message: "双击任意曲目开始播放，播放过的歌曲会出现在这里。",
                symbol: "chart.bar",
                actionLabel: nil
            )
        case .library:
            EmptyStateView(
                title: "资料库是空的",
                message: "把音乐文件夹拖到窗口，或点下方的「导入音乐文件夹…」开始建立资料库。",
                symbol: "music.note.list",
                actionLabel: "导入音乐文件夹…",
                onAction: { importer.presentOpenPanel() }
            )
        case .album:
            EmptyStateView(
                title: "这张专辑没有曲目",
                message: "专辑里的曲目可能已被移动或删除，去「全部曲目」看看其他音乐。",
                symbol: "square.stack",
                actionLabel: nil
            )
        case .artist:
            EmptyStateView(
                title: "这位艺术家没有曲目",
                message: "艺术家的曲目可能已被移动或删除，去「全部曲目」看看其他音乐。",
                symbol: "person",
                actionLabel: nil
            )
        case .playlist:
            EmptyStateView(
                title: "歌单是空的",
                message: "去「全部曲目」里选中歌曲，再用「加入歌单」把它们放进来。",
                symbol: "music.note",
                actionLabel: "去全部曲目挑选歌曲",
                onAction: { NotificationCenter.default.post(name: .showAllTracks, object: nil) }
            )
        case .folder:
            EmptyStateView(
                title: "这个文件夹没有曲目",
                message: "文件夹里的音频文件可能已被移动。右键文件夹选择「重新扫描」。",
                symbol: "folder",
                actionLabel: nil
            )
            }
        }
    }

    private var showsBackButton: Bool {
        switch selection {
        case .album, .artist: onBack != nil
        default: false
        }
    }

    private var backButtonTitle: String {
        switch selection {
        case .album: String(localized: "返回专辑")
        case .artist: String(localized: "返回艺术家")
        default: String(localized: "返回")
        }
    }

    @ToolbarContentBuilder
    private func toolbarContent(_ tracks: [Track]) -> some ToolbarContent {
        if showsBackButton, let onBack {
            ToolbarItem(placement: .navigation) {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                }
                .help(backButtonTitle)
                .accessibilityLabel(backButtonTitle)
            }
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Button(action: playAll) {
                Label("播放全部", systemImage: "play.fill")
            }
            .disabled(tracks.isEmpty)
            .help("播放全部")

            Button(action: shuffleAll) {
                Label("随机播放", systemImage: "shuffle")
            }
            .disabled(tracks.isEmpty)
            .help("随机播放")

            Menu {
                ForEach(sortedPlaylists) { playlist in
                    Button(playlist.name) { addToPlaylist(playlist) }
                }
                if !playlists.isEmpty { Divider() }
                Button("新建歌单并添加…") { showNewPlaylistFromSelection = true }
            } label: {
                Label("加入歌单", systemImage: "plus")
            }
            .disabled(selectedIDs.isEmpty)
            .help("把选中歌曲加入歌单")

            Menu {
                if currentPlaylist != nil {
                    Toggle("默认顺序", isOn: Binding(
                        get: { usesPlaylistOrder },
                        set: { if $0 { usesPlaylistOrder = true; saveSortPreference() } }
                    ))
                    Divider()
                }
                ForEach(TrackSortKey.allCases) { key in
                    Toggle(key.label, isOn: Binding(
                        get: { !usesPlaylistOrder && effectiveSortKey == key },
                        set: { if $0 { sortKey = key; usesPlaylistOrder = false; saveSortPreference() } }
                    ))
                    .disabled((isMostPlayed || isRecentlyAdded) && key != effectiveSortKey)
                }
                Divider()
                Toggle("升序排列", isOn: Binding(
                    get: { ascending },
                    set: { if $0 { ascending = true; saveSortPreference() } }
                ))
                .disabled(usesPlaylistOrder)
                Toggle("降序排列", isOn: Binding(
                    get: { !ascending },
                    set: { if $0 { ascending = false; saveSortPreference() } }
                ))
                .disabled(usesPlaylistOrder)
            } label: {
                Label("排序", systemImage: "arrow.up.arrow.down")
            }
            .help("排序：\(usesPlaylistOrder ? String(localized: "默认顺序") : effectiveSortKey.label)")

            Menu {
                Button(role: .destructive) {
                    showDeleteConfirm = true
                } label: {
                    Label("从资料库删除…", systemImage: "trash")
                }
                .disabled(selectedIDs.isEmpty)

                Button(action: favoriteSelected) {
                    Label("收藏选中歌曲", systemImage: "heart")
                }
                .disabled(selectedIDs.isEmpty)

                if currentPlaylist != nil {
                    Button(action: removeSelectedFromPlaylist) {
                        Label("从当前歌单移除", systemImage: "minus.circle")
                    }
                    .disabled(selectedIDs.isEmpty)
                }

                Divider()

                Button(action: { Task { await importer.refreshMissingStatus() } }) {
                    Label("刷新丢失状态", systemImage: "arrow.clockwise")
                }
            } label: {
                Label("更多", systemImage: "ellipsis.circle")
            }
            .help("更多操作")
        }
    }

    // MARK: - 排序偏好
    //
    // 存储策略：
    // - 歌单 / 音乐文件夹：可动态增删，偏好跟随模型写入 SwiftData
    //   （Playlist.usesDefaultOrder / sortKeyRaw / sortAscending，
    //    LibraryFolder.sortKeyRaw / sortAscending）；
    // - 固定选项卡（全部曲目、收藏、最近添加、最常播放）：按 selection 写入 UserDefaults；
    // - 专辑 / 艺术家：所有专辑共用一套 key，所有艺术家共用另一套 key。
    //
    // 歌单 / 文件夹分支不读写 UserDefaults，避免数据库与旧 key 两套状态并存。

    private var fixedSortKeyDefaultsKey: String { "trackSort.\(selection.id).key" }
    private var fixedSortAscendingDefaultsKey: String { "trackSort.\(selection.id).ascending" }

    private func loadSharedSortPreference(keyPrefix: String) {
        let defaults = UserDefaults.standard
        sortKey = TrackSortKey(rawValue: defaults.string(forKey: "trackSort.\(keyPrefix).key") ?? "") ?? .title
        ascending = defaults.object(forKey: "trackSort.\(keyPrefix).ascending") as? Bool ?? true
    }

    private func saveSharedSortPreference(keyPrefix: String) {
        let defaults = UserDefaults.standard
        defaults.set(effectiveSortKey.rawValue, forKey: "trackSort.\(keyPrefix).key")
        defaults.set(ascending, forKey: "trackSort.\(keyPrefix).ascending")
    }

    private func loadSortPreference() {
        switch selection {
        case .playlist(let id):
            // 只从 SwiftData 读取；旧版本没有为歌单写过 UserDefaults
            guard let playlist = playlists.first(where: { $0.uid == id }) else {
                usesPlaylistOrder = true
                return
            }
            usesPlaylistOrder = playlist.usesDefaultOrder
            if !playlist.usesDefaultOrder {
                sortKey = TrackSortKey(rawValue: playlist.sortKeyRaw ?? "") ?? .title
                ascending = playlist.sortAscending
            }
        case .folder(let id):
            // 只从 SwiftData 读取；旧版本没有为文件夹写过 UserDefaults
            guard let folder = folders.first(where: { $0.uid == id }) else { return }
            usesPlaylistOrder = false
            sortKey = TrackSortKey(rawValue: folder.sortKeyRaw ?? "") ?? .title
            ascending = folder.sortAscending
        case .library(let filter):
            usesPlaylistOrder = false
            let defaults = UserDefaults.standard
            if filter == .mostPlayed {
                sortKey = .playCount
                ascending = defaults.object(forKey: fixedSortAscendingDefaultsKey) as? Bool ?? false
            } else if filter == .recent {
                sortKey = .addedAt
                ascending = defaults.object(forKey: fixedSortAscendingDefaultsKey) as? Bool ?? false
            } else {
                sortKey = TrackSortKey(rawValue: defaults.string(forKey: fixedSortKeyDefaultsKey) ?? "") ?? .title
                ascending = defaults.object(forKey: fixedSortAscendingDefaultsKey) as? Bool ?? true
            }
        case .album:
            usesPlaylistOrder = false
            loadSharedSortPreference(keyPrefix: "album")
        case .artist:
            usesPlaylistOrder = false
            loadSharedSortPreference(keyPrefix: "artist")
        }
    }

    // MARK: - 保存排序偏好

    private func saveSortPreference() {
        switch selection {
        case .playlist(let id):
            // 写数据库，不再写 UserDefaults
            guard let playlist = playlists.first(where: { $0.uid == id }) else { return }
            playlist.usesDefaultOrder = usesPlaylistOrder
            if !usesPlaylistOrder {
                playlist.sortKeyRaw = sortKey.rawValue
                playlist.sortAscending = ascending
            }
            try? context.save()
        case .folder(let id):
            // 写数据库，不再写 UserDefaults
            guard let folder = folders.first(where: { $0.uid == id }) else { return }
            folder.sortKeyRaw = sortKey.rawValue
            folder.sortAscending = ascending
            try? context.save()
        case .library:
            let defaults = UserDefaults.standard
            defaults.set(effectiveSortKey.rawValue, forKey: fixedSortKeyDefaultsKey)
            defaults.set(ascending, forKey: fixedSortAscendingDefaultsKey)
        case .album:
            saveSharedSortPreference(keyPrefix: "album")
        case .artist:
            saveSharedSortPreference(keyPrefix: "artist")
        }
    }

    // MARK: - 行为

    private func addToPlaylist(_ playlist: Playlist) {
        LibraryActions.addToPlaylist(trackIDs: Array(selectedIDs), playlist: playlist, context: context)
    }

    private func addToPlaylist(_ playlist: Playlist, tracks: [Track]) {
        LibraryActions.addToPlaylist(trackIDs: tracks.map(\.uid), playlist: playlist, context: context)
    }

    private func contextTargets(for track: Track) -> [Track] {
        selectedIDs.contains(track.uid) ? selectedTracks : [track]
    }

    private func playableContextTargets(for track: Track) -> [Track] {
        contextTargets(for: track).filter { !$0.isMissing }
    }

    private func isMenuEnabled(_ capability: TrackMenuCapability, for track: Track) -> Bool {
        capability.isEnabled(selectionCount: selectedIDs.count, targets: contextTargets(for: track))
    }

    /// 歌曲右键菜单项的能力：是否支持多选、是否支持丢失曲目。
    private struct TrackMenuCapability {
        var supportsMultipleSelection = false
        var supportsMissing = false

        func isEnabled(selectionCount: Int, targets: [Track]) -> Bool {
            if selectionCount > 1, !supportsMultipleSelection { return false }
            if !supportsMissing, targets.contains(where: \.isMissing) { return false }
            return true
        }
    }

    private enum TrackMenuCapabilities {
        static let single = TrackMenuCapability()
        static let singleMissing = TrackMenuCapability(supportsMissing: true)
        static let multi = TrackMenuCapability(supportsMultipleSelection: true)
        static let multiMissing = TrackMenuCapability(
            supportsMultipleSelection: true,
            supportsMissing: true
        )
    }

    private var effectiveNewPlaylistName: String {
        let trimmed = newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? String(localized: "新歌单") : trimmed
    }

    private var newPlaylistNameTaken: Bool {
        LibraryActions.playlistNameExists(effectiveNewPlaylistName, context: context)
    }

    private func createPlaylistFromAlertWithSelection() {
        guard !newPlaylistNameTaken else { return }
        _ = createPlaylistWithSelection(named: effectiveNewPlaylistName)
        newPlaylistName = ""
    }

    /// 新建歌单并把当前选中歌曲加进去
    @discardableResult
    private func createPlaylistWithSelection(named name: String) -> Bool {
        guard let playlist = try? LibraryActions.createPlaylist(
            name: name,
            trackIDs: selectedTracks.map(\.uid),
            context: context
        ) else { return false }
        onOpenPlaylist(playlist.uid)
        return true
    }

    private func deleteSelected() {
        deleteTracks(selectedTracks)
        selectedIDs = []
    }

    private func deleteContextTargets() {
        let targets = contextDeleteTargets
        contextDeleteTargets = []
        deleteTracks(targets)
    }

    private func deleteTracks(_ targets: [Track]) {
        guard !targets.isEmpty else { return }
        let removed = Set(targets.map(\.uid))
        LibraryActions.deleteTracks(targets, context: context)
        player.dropTracks(withIDs: removed)
        selectedIDs.subtract(removed)
    }
}

/// 单行曲目
struct TrackRowView: View {
    let track: Track
    var showsPlayCount = false
    @State private var cloudState: CloudFileMonitor.State = .local

    var body: some View {
        HStack(spacing: 10) {
            ArtworkImage(data: track.artworkData, size: 32, title: track.artworkPlaceholderSeed)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.displayTitle)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if track.isMissing {
                Text("文件丢失")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            if displayState != .local {
                Image(systemName: displayState.symbol)
                    .font(.caption)
                    .foregroundStyle(displayState == .downloaded ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                    .help(displayState.helpText)
            }
            if showsPlayCount {
                HStack(spacing: 3) {
                    Image(systemName: "play.circle")
                    Text(verbatim: String(track.playCount))
                        .monospacedDigit()
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .help("播放次数")
            }
            Text(track.durationText)
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .opacity(track.isMissing ? 0.6 : 1)
        .contentShape(.rect)
        .task(id: track.filePath) {
            cloudState = CloudFileMonitor.shared.state(for: track.fileURL)
        }
    }

    /// 优先用监视器缓存（下载完成时缓存会更新，视图随之刷新）
    private var displayState: CloudFileMonitor.State {
        CloudFileMonitor.shared.cachedState(for: track.fileURL) ?? cloudState
    }

    private var subtitle: String {
        track.album.isEmpty ? track.displayArtist : "\(track.displayArtist) · \(track.album)"
    }
}

private extension CloudFileMonitor.State {
    var symbol: String {
        switch self {
        case .local, .cloud: "icloud"
        case .downloading: "icloud.and.arrow.down"
        case .downloaded: "checkmark.icloud.fill"
        }
    }

    var helpText: String {
        switch self {
        case .local, .cloud: String(localized: "iCloud 云端文件")
        case .downloading: String(localized: "正在从 iCloud 下载")
        case .downloaded: String(localized: "iCloud 文件已下载")
        }
    }
}

#Preview("曲目列表") {
    TrackListView(selection: .library(.all))
        .previewEnvironment(currentTrack: true)
        .frame(width: 760, height: 560)
}

#Preview("曲目行") {
    List {
        TrackRowView(track: PreviewData.sampleTrack(title: "有封面的曲目", withArtwork: true))
        TrackRowView(track: PreviewData.sampleTrack())
        TrackRowView(track: PreviewData.sampleTrack(title: "丢失的曲目", isMissing: true))
    }
    .frame(width: 560, height: 220)
}
