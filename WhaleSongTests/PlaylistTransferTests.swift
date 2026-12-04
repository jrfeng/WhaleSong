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

    func testImportMatchesByPathAndCountsUnmatched() async throws {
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

        let result = try await PlaylistTransfer.importPlaylist(data: try encode(archive), context: context)
        XCTAssertEqual(result.playlist.name, "导入的歌单")
        XCTAssertEqual(result.matched, 1)
        XCTAssertEqual(result.unmatched, 1)
        XCTAssertEqual(result.playlist.trackIDs, [track.uid])
    }

    func testImportMatchesByFileNameWhenPathDiffers() async throws {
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

        let result = try await PlaylistTransfer.importPlaylist(data: try encode(archive), context: context)
        XCTAssertEqual(result.matched, 1)
        XCTAssertEqual(result.playlist.trackIDs, [track.uid])
    }

    func testImportDuplicateNameGetsSuffix() async throws {
        _ = try! LibraryActions.createPlaylist(name: "收藏夹", context: context)
        let archive = PlaylistTransfer.Archive(
            format: PlaylistTransfer.formatIdentifier,
            version: 1,
            name: "收藏夹",
            exportedAt: .now,
            tracks: []
        )

        let result = try await PlaylistTransfer.importPlaylist(data: try encode(archive), context: context)
        XCTAssertEqual(result.playlist.name, "收藏夹 2")
        XCTAssertEqual(result.matched, 0)
    }

    func testImportRejectsInvalidFormat() async throws {
        let archive = PlaylistTransfer.Archive(
            format: "SomeOtherApp",
            version: 1,
            name: "X",
            exportedAt: .now,
            tracks: []
        )
        do {
            _ = try await PlaylistTransfer.importPlaylist(data: try encode(archive), context: context)
            XCTFail("应拒绝无效格式")
        } catch {}
    }

    func testImportFavoritesMarksMatchedTracksWithoutCreatingPlaylist() async throws {
        let t1 = insertTrack("晴天", path: "/tmp/qingtian.mp3")
        let t2 = insertTrack("七里香", path: "/tmp/qilixiang.mp3")
        let data = try PlaylistTransfer.exportData(name: "我的收藏", tracks: [t1, t2])

        let result = try await PlaylistTransfer.importFavorites(data: data, context: context)

        XCTAssertEqual(result.matched, 2)
        XCTAssertEqual(result.unmatched, 0)
        XCTAssertTrue(t1.isFavorite)
        XCTAssertTrue(t2.isFavorite)
        XCTAssertTrue((try context.fetch(FetchDescriptor<Playlist>())).isEmpty)
    }

}
