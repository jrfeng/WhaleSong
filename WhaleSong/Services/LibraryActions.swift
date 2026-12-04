import Foundation
import SwiftData

/// 资料库级别的增删操作（统一处理 SwiftData 关系与歌单里的 trackIDs）
enum LibraryActions {
    /// 侧栏「歌单」拖拽排序：把拖拽后的新顺序写回 `sortOrder`
    static func reorderPlaylists(_ playlists: [Playlist], from source: IndexSet, to destination: Int) {
        var ordered = playlists
        ordered.move(fromOffsets: source, toOffset: destination)
        for (index, playlist) in ordered.enumerated() {
            playlist.sortOrder = index
        }
    }

    /// 歌单内曲目拖拽排序：按拖拽后的可见顺序重写 `trackIDs`，
    /// 不在可见列表里的 id（例如丢失文件）保持在原来的位置
    static func reorderPlaylistTracks(
        _ playlist: Playlist,
        visibleIDs: [UUID],
        from source: IndexSet,
        to destination: Int
    ) {
        var reordered = visibleIDs
        reordered.move(fromOffsets: source, toOffset: destination)
        let visibleSet = Set(visibleIDs)
        var iterator = reordered.makeIterator()
        playlist.trackIDs = playlist.trackIDs.map { id in
            visibleSet.contains(id) ? (iterator.next() ?? id) : id
        }
    }

    /// 侧栏「音乐文件夹」拖拽排序：把拖拽后的新顺序写回 `sortOrder`
    static func reorderFolders(_ folders: [LibraryFolder], from source: IndexSet, to destination: Int) {
        var ordered = folders
        ordered.move(fromOffsets: source, toOffset: destination)
        for (index, folder) in ordered.enumerated() {
            folder.sortOrder = index
        }
    }


    /// 从资料库删除曲目：同时把所有歌单里的引用清掉
    static func deleteTracks(_ tracks: [Track], context: ModelContext) {
        guard !tracks.isEmpty else { return }
        let ids = Set(tracks.map { $0.uid })
        let playlists = (try? context.fetch(FetchDescriptor<Playlist>())) ?? []
        for playlist in playlists {
            playlist.trackIDs.removeAll { ids.contains($0) }
        }
        for track in tracks {
            // 显式断开关系，避免刚删除的曲目还留在 folder.tracks 里被重扫当成“已存在”
            track.folder?.tracks.removeAll { $0.uid == track.uid }
            context.delete(track)
        }
        try? context.save()
    }

    /// 对一组歌曲做字符串级元数据修复；返回至少改动了一首的歌曲数。
    @discardableResult
    static func repairMetadata(_ tracks: [Track], context: ModelContext) -> Int {
        var changed = 0
        for track in tracks {
            let title = MetadataTextRepair.repair(track.title)
            let artist = MetadataTextRepair.repair(track.artist)
            let album = MetadataTextRepair.repair(track.album)
            let genre = MetadataTextRepair.repair(track.genre)
            let composer = MetadataTextRepair.repair(track.composer)
            guard title != track.title || artist != track.artist || album != track.album
                    || genre != track.genre || composer != track.composer
            else { continue }

            track.title = title
            track.artist = artist
            track.album = album
            track.genre = genre
            track.composer = composer
            changed += 1
        }
        if changed > 0 { try? context.save() }
        return changed
    }

    /// 修复某个音乐文件夹里的全部歌曲。
    @discardableResult
    static func repairMetadata(in folder: LibraryFolder, context: ModelContext) -> Int {
        repairMetadata(folder.tracks, context: context)
    }

    /// 删除歌单（歌曲本身保留在资料库里）
    static func deletePlaylist(_ playlist: Playlist, context: ModelContext) {
        context.delete(playlist)
        try? context.save()
    }

    /// 从资料库移除文件夹。deleteTracksInFolder = true 时一并删除其中的曲目
    /// - Returns: 被删除曲目的 uid，供播放器同步清理队列
    @discardableResult
    static func removeFolder(_ folder: LibraryFolder, deleteTracksInFolder: Bool, context: ModelContext) -> Set<UUID> {
        var removedIDs: Set<UUID> = []
        if deleteTracksInFolder {
            // 除了关系里的曲目，再按路径兜底：老数据或关系未建立时也不会残留
            let base = folder.path.hasSuffix("/") ? folder.path : folder.path + "/"
            let all = (try? context.fetch(FetchDescriptor<Track>())) ?? []
            let targets = all.filter { track in
                track.folder?.uid == folder.uid || track.filePath.hasPrefix(base)
            }
            removedIDs = Set(targets.map(\.uid))
            deleteTracks(targets, context: context)
        } else {
            for track in folder.tracks {
                track.folder = nil
            }
        }
        if !removedIDs.isEmpty {
            // 再兜一层：确保所有歌单都不再引用这些曲目
            for playlist in (try? context.fetch(FetchDescriptor<Playlist>())) ?? [] {
                playlist.trackIDs.removeAll { removedIDs.contains($0) }
            }
        }
        context.delete(folder)
        try? context.save()
        return removedIDs
    }

    /// 把曲目加入歌单（保持歌单原有顺序，追加到末尾）
    static func addToPlaylist(trackIDs: [UUID], playlist: Playlist, context: ModelContext) {
        let tracks = tracksFor(ids: trackIDs, context: context)
        playlist.append(contentsOf: tracks)
        try? context.save()
    }

    static func removeFromPlaylist(trackIDs: [UUID], playlist: Playlist, context: ModelContext) {
        let idSet = Set(trackIDs)
        playlist.trackIDs.removeAll { idSet.contains($0) }
        playlist.modifiedAt = .now
        try? context.save()
    }

    enum PlaylistNameError: LocalizedError, Equatable {
        case duplicate
        var errorDescription: String? { String(localized: "已有同名歌单") }
    }

    /// 歌单名是否已被占用（去掉首尾空格后比较，大小写视为不同）
    static func playlistNameExists(_ name: String, context: ModelContext) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let all = (try? context.fetch(FetchDescriptor<Playlist>())) ?? []
        return all.contains { $0.name == trimmed }
    }

    /// 新建歌单；重名时抛 `PlaylistNameError.duplicate`
    @discardableResult
    static func createPlaylist(name: String, trackIDs: [UUID] = [], context: ModelContext) throws -> Playlist {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? String(localized: "未命名歌单") : trimmed
        guard !playlistNameExists(finalName, context: context) else {
            throw PlaylistNameError.duplicate
        }
        let playlist = Playlist(name: finalName, trackIDs: trackIDs)
        playlist.accentIndex = abs(trimmed.hashValue % 6)
        let existing = (try? context.fetch(FetchDescriptor<Playlist>())) ?? []
        playlist.sortOrder = (existing.map(\.sortOrder).max() ?? -1) + 1
        context.insert(playlist)
        try? context.save()
        return playlist
    }

    /// 按 ids 顺序取回曲目对象
    static func tracksFor(ids: [UUID], context: ModelContext) -> [Track] {
        guard !ids.isEmpty else { return [] }
        let queryIDs = Array(Set(ids))
        let descriptor = FetchDescriptor<Track>(
            predicate: #Predicate<Track> { queryIDs.contains($0.uid) }
        )
        let found = (try? context.fetch(descriptor)) ?? []
        let index: [UUID: Int] = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($0.element, $0.offset) })
        return found.sorted { (index[$0.uid] ?? Int.max) < (index[$1.uid] ?? Int.max) }
    }
}
