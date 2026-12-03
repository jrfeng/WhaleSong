import XCTest
import SwiftData
@testable import WhaleSong

/// 歌单 JSON 导入 / 导出测试
@MainActor
final class PlaylistTransferTests: XCTestCase {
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
    private func insertTrack(
        _ title: String,
        path: String,
        artist: String = "艺术家",
        album: String = "专辑"
    ) -> Track {
        let track = Track(title: title, artist: artist, album: album, filePath: path)
        context.insert(track)
        return track
    }

    private func encode(_ archive: PlaylistTransfer.Archive) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(archive)
    }

    func testExportProducesReadableJSON() throws {
        let track = insertTrack("晴天", path: "/tmp/qingtian.mp3")
        let playlist = try! LibraryActions.createPlaylist(name: "周杰伦", trackIDs: [track.uid], context: context)

        let data = try PlaylistTransfer.exportData(playlist: playlist, tracks: [track])
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["format"] as? String, PlaylistTransfer.formatIdentifier)
        XCTAssertEqual(json["name"] as? String, "周杰伦")

        let entries = try XCTUnwrap(json["tracks"] as? [[String: Any]])
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?["title"] as? String, "晴天")
        XCTAssertEqual(entries.first?["filePath"] as? String, "/tmp/qingtian.mp3")
    }

    func testExportIncludesSortPreference() throws {
        let track = insertTrack("晴天", path: "/tmp/qingtian.mp3")
        let playlist = try! LibraryActions.createPlaylist(name: "偏好", trackIDs: [track.uid], context: context)
        playlist.usesDefaultOrder = false
        playlist.sortKeyRaw = TrackSortKey.artist.rawValue
        playlist.sortAscending = false
        try context.save()

        let data = try PlaylistTransfer.exportData(playlist: playlist, tracks: [track])
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["usesDefaultOrder"] as? Bool, false)
        XCTAssertEqual(json["sortKeyRaw"] as? String, "artist")
        XCTAssertEqual(json["sortAscending"] as? Bool, false)
    }

    func testImportRestoresSortPreference() throws {
        let track = insertTrack("晴天", path: "/tmp/qingtian.mp3")
        let archive = PlaylistTransfer.Archive(
            format: PlaylistTransfer.formatIdentifier,
            version: 2,
            name: "带偏好",
            exportedAt: .now,
            tracks: [
                .init(title: "晴天", artist: "周杰伦", album: "叶惠美", fileName: "qingtian.mp3", filePath: "/tmp/qingtian.mp3")
            ],
            usesDefaultOrder: false,
            sortKeyRaw: TrackSortKey.duration.rawValue,
            sortAscending: false
        )

        let result = try PlaylistTransfer.importPlaylist(data: try encode(archive), context: context)
        XCTAssertEqual(result.playlist.usesDefaultOrder, false)
        XCTAssertEqual(result.playlist.sortKeyRaw, "duration")
        XCTAssertEqual(result.playlist.sortAscending, false)
    }

    func testImportOldArchiveKeepsDefaultOrder() throws {
        let archive = PlaylistTransfer.Archive(
            format: PlaylistTransfer.formatIdentifier,
            version: 1,
            name: "旧版",
            exportedAt: .now,
            tracks: []
        )

        let result = try PlaylistTransfer.importPlaylist(data: try encode(archive), context: context)
        XCTAssertTrue(result.playlist.usesDefaultOrder)
        XCTAssertNil(result.playlist.sortKeyRaw)
    }

    func testImportMatchesByPathAndCountsUnmatched() throws {
        let track = insertTrack("晴天", path: "/tmp/qingtian.mp3")
        let archive = PlaylistTransfer.Archive(
            format: PlaylistTransfer.formatIdentifier,
            version: 1,
            name: "导入的歌单",
            exportedAt: .now,
            tracks: [
                .init(title: "晴天", artist: "周杰伦", album: "叶惠美", fileName: "qingtian.mp3", filePath: "/tmp/qingtian.mp3"),
                .init(title: "不存在", artist: "某人", album: "某专辑", fileName: "missing.mp3", filePath: "/tmp/missing.mp3")
            ]
        )

        let result = try PlaylistTransfer.importPlaylist(data: try encode(archive), context: context)
        XCTAssertEqual(result.playlist.name, "导入的歌单")
        XCTAssertEqual(result.matched, 1)
        XCTAssertEqual(result.unmatched, 1)
        XCTAssertEqual(result.playlist.trackIDs, [track.uid])
    }

    func testImportMatchesByFileNameWhenPathDiffers() throws {
        let track = insertTrack("晴天", path: "/Users/a/Music/qingtian.mp3")
        let archive = PlaylistTransfer.Archive(
            format: PlaylistTransfer.formatIdentifier,
            version: 1,
            name: "跨机器",
            exportedAt: .now,
            tracks: [
                .init(title: "晴天", artist: "周杰伦", album: "叶惠美", fileName: "qingtian.mp3", filePath: "/Users/b/Music/qingtian.mp3")
            ]
        )

        let result = try PlaylistTransfer.importPlaylist(data: try encode(archive), context: context)
        XCTAssertEqual(result.matched, 1)
        XCTAssertEqual(result.playlist.trackIDs, [track.uid])
    }

    func testImportDuplicateNameGetsSuffix() throws {
        _ = try! LibraryActions.createPlaylist(name: "收藏夹", context: context)
        let archive = PlaylistTransfer.Archive(
            format: PlaylistTransfer.formatIdentifier,
            version: 1,
            name: "收藏夹",
            exportedAt: .now,
            tracks: []
        )

        let result = try PlaylistTransfer.importPlaylist(data: try encode(archive), context: context)
        XCTAssertEqual(result.playlist.name, "收藏夹 2")
        XCTAssertEqual(result.matched, 0)
    }

    func testImportRejectsInvalidFormat() throws {
        let archive = PlaylistTransfer.Archive(
            format: "SomeOtherApp",
            version: 1,
            name: "X",
            exportedAt: .now,
            tracks: []
        )
        XCTAssertThrowsError(try PlaylistTransfer.importPlaylist(data: try encode(archive), context: context))
    }
}
