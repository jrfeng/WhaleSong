import AppKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// 侧边栏歌单行
struct SidebarPlaylistRow: View {
    let playlist: Playlist

    var body: some View {
        Label(playlist.name, systemImage: "music.note.list")
    }
}

/// 侧边栏文件夹行
struct SidebarFolderRow: View {
    let folder: LibraryFolder

    /// 图标只在路径变化时算一次：`body` 里不能做磁盘 I/O，也不能读写 @Observable 缓存，
    /// 否则 Mission Control / 窗口快照这类高频重绘场景会反复触发 AttributeGraph 失效，表现成图标闪烁
    @State private var symbol = "folder"

    var body: some View {
        Label(folder.name, systemImage: symbol)
            .task(id: "\(folder.path)|\(folder.isVolumeMounted)") {
                symbol = Self.symbol(for: folder)
            }
    }

    /// iCloud 里的文件夹用云盘图标，替代普通文件夹图标
    private static func symbol(for folder: LibraryFolder) -> String {
        if folder.isNetworkVolume && !folder.isVolumeMounted {
            return "externaldrive.badge.questionmark"
        }
        if CloudFileMonitor.shared.isCloudFolder(folder.url) {
            return "externaldrive.badge.icloud"
        }
        return folder.exists ? "folder" : "folder.badge.questionmark"
    }
}

/// 歌单右键菜单
struct SidebarPlaylistMenu: View {
    let playlist: Playlist
    var onRename: (Playlist) -> Void
    var onExport: (Playlist) -> Void
    var onDelete: (Playlist) -> Void

    var body: some View {
        Button("重命名…") { onRename(playlist) }
        Button("导出歌单…", systemImage: "square.and.arrow.up") { onExport(playlist) }
        Divider()
        Button("删除歌单", systemImage: "trash") { onDelete(playlist) }
    }
}

/// 文件夹右键菜单
struct SidebarFolderMenu: View {
    let folder: LibraryFolder
    var onRescan: (LibraryFolder) -> Void
    var onRefreshMissing: (LibraryFolder) -> Void
    var onRepairMetadata: (LibraryFolder) -> Void
    var onOpenInFinder: (LibraryFolder) -> Void
    var onRemove: (LibraryFolder) -> Void

    var body: some View {
        Button("重新扫描", systemImage: "arrow.clockwise") { onRescan(folder) }
        Button("刷新丢失状态", systemImage: "arrow.trianglehead.clockwise") { onRefreshMissing(folder) }
        Button("修复歌曲元数据", systemImage: "text.badge.checkmark") { onRepairMetadata(folder) }
        Button("在访达中打开", systemImage: "folder") { onOpenInFinder(folder) }
        Divider()
        Button("从资料库移除…", systemImage: "trash") { onRemove(folder) }
    }
}

/// 歌单行 + 选中标签 + 右键菜单
struct SidebarPlaylistItem: View {
    let playlist: Playlist
    var onRename: (Playlist) -> Void
    var onExport: (Playlist) -> Void
    var onDelete: (Playlist) -> Void

    var body: some View {
        SidebarPlaylistRow(playlist: playlist)
            .tag(SidebarSelection.playlist(playlist.uid))
            .contextMenu {
                SidebarPlaylistMenu(playlist: playlist, onRename: onRename, onExport: onExport, onDelete: onDelete)
            }
    }
}

/// 文件夹行 + 选中标签 + 右键菜单
struct SidebarFolderItem: View {
    let folder: LibraryFolder
    var onRescan: (LibraryFolder) -> Void
    var onRefreshMissing: (LibraryFolder) -> Void
    var onRepairMetadata: (LibraryFolder) -> Void
    var onOpenInFinder: (LibraryFolder) -> Void
    var onRemove: (LibraryFolder) -> Void

    var body: some View {
        SidebarFolderRow(folder: folder)
            .tag(SidebarSelection.folder(folder.uid))
            .contextMenu {
                SidebarFolderMenu(
                    folder: folder,
                    onRescan: onRescan,
                    onRefreshMissing: onRefreshMissing,
                    onRepairMetadata: onRepairMetadata,
                    onOpenInFinder: onOpenInFinder,
                    onRemove: onRemove
                )
            }
    }
}

/// 侧边栏：资料库智能视图 + 歌单 + 音乐文件夹
struct SidebarView: View {
    @Binding var selection: SidebarSelection?
    @Query private var playlists: [Playlist]
    @Query private var folders: [LibraryFolder]
    @Environment(\.modelContext) private var context
    @Environment(LibraryImporter.self) private var importer
    @Environment(PlayerController.self) private var player

    @State private var showNewPlaylist = false
    @State private var newPlaylistName = ""
    @State private var renameTarget: Playlist?
    @State private var renameText = ""
    @State private var folderToDelete: LibraryFolder?
    @State private var playlistToDelete: Playlist?
    @State private var transferMessage: String?
    @State private var repairMessage: String?
    @State private var favoritesMessage: String?
    @State private var folderFailureTitle = ""
    @State private var folderFailureMessage: String?

    private func exportFavorites() {
        let name = String(localized: "我的收藏")
        let favorites = (try? context.fetch(FetchDescriptor<Track>(
            predicate: #Predicate<Track> { $0.isFavorite }
        ))) ?? []
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "\(name).json"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let data = try PlaylistTransfer.exportData(name: name, tracks: favorites)
            try data.write(to: url, options: .atomic)
            favoritesMessage = String(localized: "已导出「\(name)」：\(favorites.count) 首")
        } catch {
            favoritesMessage = String(localized: "导出失败：\(error.localizedDescription)")
        }
    }

    private func importFavorites() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }

        Task {
            do {
                let data = try Data(contentsOf: url)
                let result = try await PlaylistTransfer.importFavorites(data: data, context: context)
                selection = .library(.favorites)
                let name = String(localized: "我的收藏")
                favoritesMessage = result.unmatched > 0
                    ? String(localized: "已导入「\(name)」：匹配 \(result.matched) 首，跳过 \(result.unmatched) 首")
                    : String(localized: "已导入「\(name)」：匹配 \(result.matched) 首")
            } catch {
                favoritesMessage = String(localized: "导入失败：\(error.localizedDescription)")
            }
        }
    }

    @discardableResult
    private func requireFolder(_ folder: LibraryFolder) -> Bool {
        guard folder.exists else {
            folderFailureTitle = String(localized: "提示")
            folderFailureMessage = String(localized: "「\(folder.name)」不存在或未挂载。请检查网络卷或磁盘后重试。")
            return false
        }
        return true
    }

    private func rescan(_ folder: LibraryFolder) {
        guard requireFolder(folder) else { return }
        Task {
            await importer.rescan(folder: folder)
        }
    }

    private func openInFinder(_ folder: LibraryFolder) {
        guard requireFolder(folder) else { return }
        NSWorkspace.shared.open(folder.url)
    }

    /// 「我的音乐」的展示顺序：专辑 / 艺术家紧跟在「我的收藏」下面
    private static let libraryOrder: [LibraryFilter] = [
        .all, .favorites, .albums, .artists, .recent, .mostPlayed
    ]

    // MARK: - 组：我的音乐

    private var librarySection: some View {
        Section {
            ForEach(Self.libraryOrder) { filter in
                if filter == .favorites {
                    Label(filter.label, systemImage: filter.symbol)
                        .tag(SidebarSelection.library(filter))
                        .contextMenu {
                            Button("导出我的收藏…") { exportFavorites() }
                            Button("导入到我的收藏…") { importFavorites() }
                        }
                } else {
                    Label(filter.label, systemImage: filter.symbol)
                        .tag(SidebarSelection.library(filter))
                }
            }
        } header: {
            Text("我的音乐")
        }
    }

    /// 按 sortOrder 排序；旧记录 sortOrder 都是 0，用 createdAt 兜底保持原顺序
    private var sortedPlaylists: [Playlist] {
        playlists.sorted { lhs, rhs in
            if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
            return lhs.createdAt < rhs.createdAt
        }
    }

    private func movePlaylists(from source: IndexSet, to destination: Int) {
        LibraryActions.reorderPlaylists(sortedPlaylists, from: source, to: destination)
        try? context.save()
    }

    // MARK: - 组：歌单

    private var playlistsSection: some View {
        Section {
            ForEach(sortedPlaylists) { playlist in
                SidebarPlaylistItem(
                    playlist: playlist,
                    onRename: beginRename,
                    onExport: exportPlaylist,
                    onDelete: { playlistToDelete = $0 }
                )
            }
            .onDelete(perform: deletePlaylists)
            .onMove(perform: movePlaylists)

            // 添加按钮始终作为分组的最后一行显示
            Button {
                showNewPlaylist = true
            } label: {
                Label {
                    Text("新建歌单")
                } icon: {
                }
            }
            .buttonStyle(.link)
            .help("创建一个新歌单")

            Button {
                importPlaylist()
            } label: {
                Label {
                    Text("导入歌单…")
                } icon: {
                }
            }
            .buttonStyle(.link)
            .help("从 JSON 文件导入歌单")
        } header: {
            Text("歌单")
        }
    }

    /// 按 sortOrder 排序；旧的资料库记录 sortOrder 都是 0，用 addedAt 兜底保持原顺序
    private var sortedFolders: [LibraryFolder] {
        folders.sorted { lhs, rhs in
            if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
            return lhs.addedAt < rhs.addedAt
        }
    }

    private func moveFolders(from source: IndexSet, to destination: Int) {
        LibraryActions.reorderFolders(sortedFolders, from: source, to: destination)
        try? context.save()
    }

    // MARK: - 组：音乐文件夹

    private var foldersSection: some View {
        Section {
            ForEach(sortedFolders) { folder in
                SidebarFolderItem(
                    folder: folder,
                    onRescan: rescan,
                    onRefreshMissing: { folder in
                        guard requireFolder(folder) else { return }
                        Task { await importer.refreshMissingStatus() }
                    },
                    onRepairMetadata: { folder in
                        guard requireFolder(folder) else { return }
                        let count = LibraryActions.repairMetadata(in: folder, context: context)
                        repairMessage = count > 0
                            ? String(localized: "已修复 \(count) 首歌曲的元数据。")
                            : String(localized: "没有发现可修复的乱码。")
                    },
                    onOpenInFinder: openInFinder,
                    onRemove: { folderToDelete = $0 }
                )
            }
            .onMove(perform: moveFolders)

            // 添加按钮始终作为分组的最后一行显示
            Button {
                importer.presentOpenPanel()
            } label: {
                Text(Image(nsImage: SymbolImage.raster("plus")))
                    .baselineOffset(SymbolImage.baselineOffset(for: "plus"))
                    + Text(verbatim: "  ")
                    + Text("添加音乐文件夹")
            }
            .buttonStyle(.link)
            .help("选择要导入的音乐文件夹")
            .disabled(importer.isImporting)
        } header: {
            Text("音乐文件夹")
        }
    }

    private func exportPlaylist(_ playlist: Playlist) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "\(playlist.name).json"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let orderedTracks = LibraryActions.tracksFor(ids: playlist.trackIDs, context: context)
        do {
            let data = try PlaylistTransfer.exportData(playlist: playlist, tracks: orderedTracks)
            try data.write(to: url, options: .atomic)
            transferMessage = String(localized: "已导出「\(playlist.name)」：\(orderedTracks.count) 首")
        } catch {
            transferMessage = String(localized: "导出失败：\(error.localizedDescription)")
        }
    }

    private func importPlaylist() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }

        Task {
            do {
                let data = try Data(contentsOf: url)
                let result = try await PlaylistTransfer.importPlaylist(data: data, context: context)
                selection = .playlist(result.playlist.uid)
                transferMessage = result.unmatched > 0
                    ? String(localized: "已导入「\(result.playlist.name)」：匹配 \(result.matched) 首，跳过 \(result.unmatched) 首")
                    : String(localized: "已导入「\(result.playlist.name)」：匹配 \(result.matched) 首")
            } catch {
                transferMessage = String(localized: "导入失败：\(error.localizedDescription)")
            }
        }
    }

    private func beginRename(_ target: Playlist) {
        renameTarget = target
        // 先让 alert 出现，再写入旧名字：同步写入时第二次打开会拿到空输入框
        DispatchQueue.main.async {
            renameText = target.name
            // 弹窗出现后全选旧名字，方便直接输入新名字覆盖
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
            }
        }
    }

    private func deletePlaylists(_ offsets: IndexSet) {
        for index in offsets {
            LibraryActions.deletePlaylist(playlists[index], context: context)
        }
    }

    private var effectiveNewPlaylistName: String {
        let trimmed = newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? String(localized: "新歌单") : trimmed
    }

    private var newPlaylistNameTaken: Bool {
        LibraryActions.playlistNameExists(effectiveNewPlaylistName, context: context)
    }

    private func createPlaylistFromAlert() {
        guard !newPlaylistNameTaken else { return }
        _ = createPlaylist(named: effectiveNewPlaylistName)
        newPlaylistName = ""
    }

    @discardableResult
    private func createPlaylist(named name: String) -> Bool {
        guard let playlist = try? LibraryActions.createPlaylist(name: name, context: context) else {
            return false
        }
        selection = .playlist(playlist.uid)
        return true
    }

    // MARK: - 侧栏列表

    var body: some View {
        List(selection: $selection) {
            librarySection
            playlistsSection
            foldersSection
            ListBottomSpacer()
        }
        .listStyle(.sidebar)

        .listSectionSeparator(.hidden)
        .navigationTitle("Whale Song")
        .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 300)
        // 窗口在 Mission Control 中反复失去/恢复 key 时，侧栏行会跟着做隐式动画，
        // 表现为图标闪烁；侧栏本身不需要动画，直接关掉
        .transaction { $0.disablesAnimations = true }
        .alert("歌单导入 / 导出", isPresented: Binding(
            get: { transferMessage != nil },
            set: { if !$0 { transferMessage = nil } }
        )) {
            Button("好") { transferMessage = nil }
        } message: {
            Text(transferMessage ?? "")
        }
        .alert("我的收藏", isPresented: Binding(
            get: { favoritesMessage != nil },
            set: { if !$0 { favoritesMessage = nil } }
        )) {
            Button("好") { favoritesMessage = nil }
        } message: {
            Text(favoritesMessage ?? "")
        }
        .alert("修复歌曲元数据", isPresented: Binding(
            get: { repairMessage != nil },
            set: { if !$0 { repairMessage = nil } }
        )) {
            Button("好") { repairMessage = nil }
        } message: {
            Text(repairMessage ?? "")
        }
        .alert(folderFailureTitle, isPresented: Binding(
            get: { folderFailureMessage != nil },
            set: { if !$0 { folderFailureMessage = nil } }
        )) {
            Button("好") { folderFailureMessage = nil }
        } message: {
            Text(folderFailureMessage ?? "")
        }
        .onReceive(NotificationCenter.default.publisher(for: .newPlaylistRequested)) { _ in
            showNewPlaylist = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .importPlaylistRequested)) { _ in
            importPlaylist()
        }
        .alert("新建歌单", isPresented: $showNewPlaylist) {
            TextField("歌单名称", text: $newPlaylistName)
            Button("创建") { createPlaylistFromAlert() }
                .disabled(newPlaylistNameTaken)
            Button("取消", role: .cancel) { newPlaylistName = "" }
        }
        Color.clear
            .frame(width: 0, height: 0)
            .id(renameTarget?.uid)
            .alert("重命名歌单", isPresented: Binding(
                get: { renameTarget != nil },
                set: { if !$0 { renameTarget = nil } }
            )) {
            TextField("歌单名称", text: $renameText)
            Button("保存") {
                if let target = renameTarget {
                    let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        target.name = trimmed
                        target.modifiedAt = .now
                        try? context.save()
                    }
                }
                renameTarget = nil
            }
            Button("取消", role: .cancel) { renameTarget = nil }
        }
        .alert("删除歌单", isPresented: Binding(
            get: { playlistToDelete != nil },
            set: { if !$0 { playlistToDelete = nil } }
        )) {
            Button("删除", role: .destructive) {
                if let target = playlistToDelete {
                    LibraryActions.deletePlaylist(target, context: context)
                    if case .playlist(let id) = selection, id == target.uid {
                        selection = .library(.all)
                    }
                }
                playlistToDelete = nil
            }
            Button("取消", role: .cancel) { playlistToDelete = nil }
        } message: {
            Text("歌单删除后将无法恢复，是否删除歌单「\(playlistToDelete?.name ?? "")」？")
        }
        .alert("从资料库移除文件夹", isPresented: Binding(
            get: { folderToDelete != nil },
            set: { if !$0 { folderToDelete = nil } }
        ), presenting: folderToDelete) { folder in
            Button("移除", role: .destructive) {
                let removed = LibraryActions.removeFolder(folder, deleteTracksInFolder: true, context: context)
                player.dropTracks(withIDs: removed)
                if case .folder(let id) = selection, id == folder.uid {
                    selection = .library(.all)
                }
                folderToDelete = nil
            }
            Button("取消", role: .cancel) { folderToDelete = nil }
        } message: { folder in
            Text("移除「\(folder.name)」会同时删除其中 \(folder.tracks.count) 首曲目的资料库记录（不会删除文件）。")
                + Text(verbatim: "\n")
                + Text("已添加到歌单中的音乐也将被移除！")
        }
    }
}

#Preview("侧边栏") {
    SidebarView(selection: .constant(.library(.all)))
        .previewEnvironment()
        .frame(width: 240, height: 560)
}
