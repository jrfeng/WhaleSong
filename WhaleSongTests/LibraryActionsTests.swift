import XCTest
import SwiftData
@testable import WhaleSong

/// 资料库操作与筛选/排序测试
@MainActor
final class LibraryActionsTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!

    override func setUp() {
        super.setUp()
        let schema = Schema([Track.self, Playlist.self, LibraryFolder.self])
        let config = ModelConfiguration(isStoredInMemoryOnly: true, allowsSave: true)
        container = try! ModelContainer(for: schema, configurations: [config])
        context = container.mainContext
    }

    @discardableResult
    private func insertTrack(title: String, path: String, folder: LibraryFolder? = nil) -> Track {
        let track = Track(title: title, filePath: path)
        if let folder {
            track.folder = folder
            folder.tracks.append(track)
        }
        context.insert(track)
        return track
    }

    private func fetchTracks() -> [Track] {
        (try? context.fetch(FetchDescriptor<Track>())) ?? []
    }

    private func fetchPlaylists() -> [Playlist] {
        (try? context.fetch(FetchDescriptor<Playlist>())) ?? []
    }

    // MARK: - 收藏

    func testFavoriteToggle() {
        let track = insertTrack(title: "收藏测试", path: "/tmp/fav.mp3")
        XCTAssertFalse(track.isFavorite)

        track.isFavorite = true
        try? context.save()
        XCTAssertTrue(LibraryFilter.favorites.matches(track))
        XCTAssertTrue(LibraryFilter.all.matches(track))

        track.isFavorite = false
        XCTAssertTrue(LibraryFilter.all.matches(track))
    }

    func testRecentAndMostPlayedFilters() {
        let fresh = insertTrack(title: "新加入", path: "/tmp/fresh.mp3")
        let old = Track(title: "老曲目", filePath: "/tmp/old.mp3", addedAt: Date().addingTimeInterval(-40 * 86400))
        context.insert(old)
        let played = insertTrack(title: "常听", path: "/tmp/played.mp3")
        played.playCount = 5

        XCTAssertTrue(LibraryFilter.recent.matches(fresh))
        XCTAssertFalse(LibraryFilter.recent.matches(old), "超过 30 天不算最近添加")
        XCTAssertTrue(LibraryFilter.mostPlayed.matches(played))
        XCTAssertFalse(LibraryFilter.mostPlayed.matches(fresh))
    }

    // MARK: - 歌单

    func testCreatePlaylistWithTracks() {
        let a = insertTrack(title: "A", path: "/tmp/a.mp3")
        let b = insertTrack(title: "B", path: "/tmp/b.mp3")
        let playlist = try! LibraryActions.createPlaylist(name: "我的歌单", trackIDs: [a.uid, b.uid], context: context)

        XCTAssertEqual(playlist.count, 2)
        XCTAssertEqual(fetchPlaylists().count, 1)
        XCTAssertEqual(LibraryActions.tracksFor(ids: playlist.trackIDs, context: context).map { $0.uid },
                       [a.uid, b.uid])
    }

    func testAddAndRemoveFromPlaylist() {
        let a = insertTrack(title: "A", path: "/tmp/a.mp3")
        let b = insertTrack(title: "B", path: "/tmp/b.mp3")
        let playlist = try! LibraryActions.createPlaylist(name: "追加", context: context)

        LibraryActions.addToPlaylist(trackIDs: [a.uid, b.uid], playlist: playlist, context: context)
        XCTAssertEqual(playlist.count, 2)

        // 重复加入应被忽略
        LibraryActions.addToPlaylist(trackIDs: [a.uid], playlist: playlist, context: context)
        XCTAssertEqual(playlist.count, 2)

        LibraryActions.removeFromPlaylist(trackIDs: [a.uid], playlist: playlist, context: context)
        XCTAssertEqual(playlist.trackIDs, [b.uid])
    }

    func testDeleteTracksStripsAllPlaylists() {
        let a = insertTrack(title: "A", path: "/tmp/a.mp3")
        let b = insertTrack(title: "B", path: "/tmp/b.mp3")
        let c = insertTrack(title: "C", path: "/tmp/c.mp3")
        let p1 = try! LibraryActions.createPlaylist(name: "P1", trackIDs: [a.uid, b.uid], context: context)
        let p2 = try! LibraryActions.createPlaylist(name: "P2", trackIDs: [a.uid, c.uid], context: context)

        LibraryActions.deleteTracks([a], context: context)
        try? context.save()

        XCTAssertEqual(p1.trackIDs, [b.uid])
        XCTAssertEqual(p2.trackIDs, [c.uid])
        XCTAssertEqual(fetchTracks().count, 2)
    }

    func testDeletePlaylistRemovesIt() {
        let a = insertTrack(title: "A", path: "/tmp/a.mp3")
        let playlist = try! LibraryActions.createPlaylist(name: "要删除", trackIDs: [a.uid], context: context)
        LibraryActions.deletePlaylist(playlist, context: context)
        try? context.save()

        XCTAssertTrue(fetchPlaylists().isEmpty)
        // 曲目本身保留
        XCTAssertEqual(fetchTracks().count, 1)
    }

    func testRemoveFolderDeletesOnlyItsTracks() {
        let folder = LibraryFolder(path: "/tmp/folder-a", name: "folder-a")
        context.insert(folder)
        let inside = insertTrack(title: "Inside", path: "/tmp/folder-a/song.mp3", folder: folder)
        let outside = insertTrack(title: "Outside", path: "/tmp/other/song.mp3")
        let playlist = try! LibraryActions.createPlaylist(name: "混合", trackIDs: [inside.uid, outside.uid], context: context)

        XCTAssertEqual(folder.trackCount, 1)
        let removed = LibraryActions.removeFolder(folder, deleteTracksInFolder: true, context: context)
        try? context.save()
        XCTAssertEqual(removed, [inside.uid], "应返回被删除的曲目 id，供播放器清理队列")

        let remaining = fetchTracks()
        XCTAssertEqual(remaining.map { $0.title }, ["Outside"])
        XCTAssertEqual(playlist.trackIDs, [outside.uid], "歌单里的失效引用应被清除")
    }

    func testRemoveFolderAlsoDropsTracksWithoutRelationship() {
        let folder = LibraryFolder(path: "/tmp/legacy-folder", name: "legacy")
        context.insert(folder)
        // 关系没建立（老数据/异常），但文件确实在目录下
        insertTrack(title: "Orphan", path: "/tmp/legacy-folder/song.mp3")
        insertTrack(title: "Sibling", path: "/tmp/legacy-folder2/song.mp3")

        LibraryActions.removeFolder(folder, deleteTracksInFolder: true, context: context)
        try? context.save()

        let titles = Set(fetchTracks().map(\.title))
        XCTAssertFalse(titles.contains("Orphan"), "目录下的曲目应一并删除")
        XCTAssertTrue(titles.contains("Sibling"), "前缀相似的其他目录不受影响")
    }

    func testRemoveFolderClearsPlaylistReferencesForOrphanTracks() {
        let folder = LibraryFolder(path: "/tmp/legacy-playlist", name: "legacy")
        context.insert(folder)
        let orphan = insertTrack(title: "Orphan", path: "/tmp/legacy-playlist/a.mp3")
        let playlist = try! LibraryActions.createPlaylist(name: "含孤儿", trackIDs: [orphan.uid], context: context)

        LibraryActions.removeFolder(folder, deleteTracksInFolder: true, context: context)
        try? context.save()

        XCTAssertTrue(playlist.trackIDs.isEmpty, "歌单里不应再引用已删除的曲目")
    }

    func testRemovedFolderTracksLeaveRecentAndMostPlayed() {
        let folder = LibraryFolder(path: "/tmp/recent-folder", name: "recent")
        context.insert(folder)
        let track = insertTrack(title: "Recent", path: "/tmp/recent-folder/song.mp3", folder: folder)
        track.addedAt = .now
        track.playCount = 3
        try? context.save()

        XCTAssertTrue(LibraryFilter.recent.matches(track))
        XCTAssertTrue(LibraryFilter.mostPlayed.matches(track))

        LibraryActions.removeFolder(folder, deleteTracksInFolder: true, context: context)
        try? context.save()

        let remaining = fetchTracks()
        XCTAssertTrue(remaining.isEmpty, "移除文件夹后曲目应全部删除")
        XCTAssertFalse(remaining.contains { LibraryFilter.recent.matches($0) })
        XCTAssertFalse(remaining.contains { LibraryFilter.mostPlayed.matches($0) })
    }

    // MARK: - 排序

    func testSortKeysOrder() {
        let x = Track(title: "乙", artist: "Z", album: "Alpha", duration: 300, filePath: "/tmp/x.mp3")
        let y = Track(title: "甲", artist: "A", album: "Beta", duration: 100, filePath: "/tmp/y.mp3")
        let z = Track(title: "丙", artist: "M", album: "Gamma", duration: 200, filePath: "/tmp/z.mp3")

        let byDuration = [x, y, z].sorted { TrackSortKey.duration.isOrderedBefore($0, $1, ascending: true) }
        XCTAssertEqual(byDuration.map { $0.duration }, [100, 200, 300])

        let byDurationDesc = [x, y, z].sorted { TrackSortKey.duration.isOrderedBefore($0, $1, ascending: false) }
        XCTAssertEqual(byDurationDesc.map { $0.duration }, [300, 200, 100])

        let byArtist = [x, y, z].sorted { TrackSortKey.artist.isOrderedBefore($0, $1, ascending: true) }
        XCTAssertEqual(byArtist.map { $0.artist }, ["A", "M", "Z"])
    }

    func testReorderFoldersWritesSortOrder() {
        let a = LibraryFolder(path: "/tmp/a", name: "A", sortOrder: 0)
        let b = LibraryFolder(path: "/tmp/b", name: "B", sortOrder: 1)
        let c = LibraryFolder(path: "/tmp/c", name: "C", sortOrder: 2)
        for folder in [a, b, c] { context.insert(folder) }

        // 把 C 拖到最前
        LibraryActions.reorderFolders([a, b, c], from: IndexSet(integer: 2), to: 0)

        XCTAssertEqual(c.sortOrder, 0)
        XCTAssertEqual(a.sortOrder, 1)
        XCTAssertEqual(b.sortOrder, 2)
    }

    func testCreatePlaylistRejectsDuplicateName() {
        _ = try! LibraryActions.createPlaylist(name: "同名", context: context)

        XCTAssertThrowsError(try LibraryActions.createPlaylist(name: "同名", context: context)) { error in
            XCTAssertEqual(error as? LibraryActions.PlaylistNameError, .duplicate)
        }
        // 前后空格会被去掉，仍然算重名
        XCTAssertThrowsError(try LibraryActions.createPlaylist(name: "  同名 ", context: context))
        // 大小写不同不算重名
        XCTAssertFalse(LibraryActions.playlistNameExists("同名ABC", context: context))
        XCTAssertNoThrow(try LibraryActions.createPlaylist(name: "同名ABC", context: context))
        XCTAssertFalse(LibraryActions.playlistNameExists("同名abc", context: context))
        XCTAssertFalse(LibraryActions.playlistNameExists("另一个名字", context: context))
    }

    func testReorderPlaylistsWritesSortOrder() {
        let a = Playlist(name: "A", sortOrder: 0)
        let b = Playlist(name: "B", sortOrder: 1)
        let c = Playlist(name: "C", sortOrder: 2)
        for playlist in [a, b, c] { context.insert(playlist) }

        LibraryActions.reorderPlaylists([a, b, c], from: IndexSet(integer: 0), to: 3)

        XCTAssertEqual(b.sortOrder, 0)
        XCTAssertEqual(c.sortOrder, 1)
        XCTAssertEqual(a.sortOrder, 2)
    }

    func testCreatePlaylistAppendsAtTheEnd() {
        _ = try! LibraryActions.createPlaylist(name: "one", context: context)
        let second = try! LibraryActions.createPlaylist(name: "two", context: context)
        let third = try! LibraryActions.createPlaylist(name: "three", context: context)

        XCTAssertEqual(second.sortOrder, 1)
        XCTAssertEqual(third.sortOrder, 2)
    }

    // MARK: - 歌单内拖拽排序

    func testReorderPlaylistTracksFollowsTheVisibleOrder() {
        let a = insertTrack(title: "a", path: "/tmp/a.mp3")
        let b = insertTrack(title: "b", path: "/tmp/b.mp3")
        let c = insertTrack(title: "c", path: "/tmp/c.mp3")
        let playlist = try! LibraryActions.createPlaylist(
            name: "p",
            trackIDs: [a.uid, b.uid, c.uid],
            context: context
        )

        LibraryActions.reorderPlaylistTracks(
            playlist,
            visibleIDs: [a.uid, b.uid, c.uid],
            from: IndexSet(integer: 0),
            to: 3
        )

        XCTAssertEqual(playlist.trackIDs, [b.uid, c.uid, a.uid])
    }

    func testReorderPlaylistTracksKeepsMissingIDsInPlace() {
        let a = insertTrack(title: "a", path: "/tmp/a.mp3")
        let b = insertTrack(title: "b", path: "/tmp/b.mp3")
        let c = insertTrack(title: "c", path: "/tmp/c.mp3")
        let missing = UUID()
        let playlist = try! LibraryActions.createPlaylist(
            name: "p",
            trackIDs: [a.uid, missing, b.uid, c.uid],
            context: context
        )

        LibraryActions.reorderPlaylistTracks(
            playlist,
            visibleIDs: [a.uid, b.uid, c.uid],
            from: IndexSet(integer: 0),
            to: 3
        )

        XCTAssertEqual(playlist.trackIDs, [b.uid, missing, c.uid, a.uid])
    }

    func testFormattingHelpers() {
        XCTAssertEqual(TimeFormatting.string(0), "0:00")
        XCTAssertEqual(TimeFormatting.string(65), "1:05")
        XCTAssertEqual(TimeFormatting.string(3725), "1:02:05")
        XCTAssertEqual(TimeFormatting.clock(70), "1:10")
        XCTAssertEqual(NumberFormatting.sampleRate(44100), "44.1 kHz")
        XCTAssertEqual(NumberFormatting.sampleRate(48000), "48 kHz")
        XCTAssertEqual(NumberFormatting.sampleRate(0), "—")
        XCTAssertTrue(NumberFormatting.bytes(1024).contains("1"), "字节数应可读")
    }
}
