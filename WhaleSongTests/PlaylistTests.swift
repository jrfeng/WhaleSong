import XCTest
@testable import WhaleSong

final class PlaylistTests: XCTestCase {
    func testAppendRemoveMove() {
        let playlist = Playlist(name: "测试")
        let a = Track(title: "A", filePath: "/tmp/a.mp3")
        let b = Track(title: "B", filePath: "/tmp/b.mp3")
        let c = Track(title: "C", filePath: "/tmp/c.mp3")

        playlist.append(a)
        playlist.append(contentsOf: [b, c])
        XCTAssertEqual(playlist.count, 3)
        XCTAssertEqual(playlist.trackIDs, [a.uid, b.uid, c.uid])

        XCTAssertEqual(playlist.index(of: b), 1)
        playlist.remove(b)
        XCTAssertEqual(playlist.trackIDs, [a.uid, c.uid])

        playlist.move(fromOffsets: IndexSet(integer: 0), toOffset: 2)
        XCTAssertEqual(playlist.trackIDs, [c.uid, a.uid])
    }

    func testDuplicateAppendIsIgnored() {
        let playlist = Playlist(name: "去重")
        let track = Track(title: "A", filePath: "/tmp/a.mp3")
        playlist.append(track)
        playlist.append(track)
        XCTAssertEqual(playlist.count, 1)
    }
}
