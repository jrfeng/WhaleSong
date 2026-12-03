import XCTest
import SwiftData
@testable import WhaleSong

final class MetadataTextRepairTests: XCTestCase {
    private var gb18030: String.Encoding {
        String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        ))
    }

    private var big5: String.Encoding {
        String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.big5.rawValue)
        ))
    }

    private func mojibake(_ text: String, encoding: String.Encoding) -> String? {
        guard let data = text.data(using: encoding) else { return nil }
        return String(data: data, encoding: .isoLatin1)
    }

    func testRepairsGBKReadAsLatin1() {
        XCTAssertEqual(MetadataTextRepair.repair("´ðÓ¦²»°®Äã"), "答应不爱你")
        XCTAssertEqual(MetadataTextRepair.repair("Ö£ÖÐ»ù"), "郑中基")
    }

    func testRepairsMixedChineseAndASCIISuffix() {
        XCTAssertEqual(
            MetadataTextRepair.repair("²»·ÖÊÖµÄÁµ°®-ÍôËÕãñ(silence)"),
            "不分手的恋爱-汪苏泷(silence)"
        )
        XCTAssertEqual(MetadataTextRepair.repair("ÍôËÕãñ(silence)"), "汪苏泷(silence)")
    }

    func testRepairsChineseWithLongASCIIPrefix() {
        XCTAssertEqual(MetadataTextRepair.repair("¶Ïµã"), "断点")
        XCTAssertEqual(
            MetadataTextRepair.repair("www.mtv123.com-ÕÅ¾´Ðù"),
            "www.mtv123.com-张敬轩"
        )
        XCTAssertEqual(
            MetadataTextRepair.repair("Hins my way£¨¸Û°æ£©"),
            "Hins my way（港版）"
        )
        XCTAssertEqual(MetadataTextRepair.repair("Hins my way（港版）"), "Hins my way（港版）")
    }

    func testRepairsUTF8Mojibake() {
        XCTAssertEqual(MetadataTextRepair.repair("æ˜¯"), "是")
        XCTAssertEqual(MetadataTextRepair.repair("Ã¤Â¸Â­"), "中")
    }

    func testRepairsBig5AndShiftJIS() throws {
        let traditional = try XCTUnwrap(mojibake("周杰倫", encoding: big5))
        XCTAssertEqual(MetadataTextRepair.repair(traditional), "周杰倫")

        let japanese = try XCTUnwrap(mojibake("こんにちは", encoding: .shiftJIS))
        XCTAssertEqual(MetadataTextRepair.repair(japanese), "こんにちは")
    }

    func testRejectsBig5FalsePositiveFromCorruptTags() {
        let title = "Colors of the Dusk - ¨¢-£¤¨²"
        let album = "My Ocean - ¡ì¨²ao-¨¹-v"
        XCTAssertEqual(MetadataTextRepair.repair(title), title)
        XCTAssertEqual(MetadataTextRepair.repair(album), album)
    }

    func testLeavesNormalTextAlone() {
        for text in [
            "Café", "Björk", "Mötley Crüe", "Beyoncé", "Dvořák", "Sigur Rós",
            "François", "Señorita", "Hello", "答应不爱你", "周杰倫", "こんにちは"
        ] {
            XCTAssertEqual(MetadataTextRepair.repair(text), text)
        }
    }

    func testClearsUnrecoverablePlaceholders() {
        for text in ["?????", "？？？？？", "�", "锟斤拷"] {
            XCTAssertEqual(MetadataTextRepair.repair(text), "")
        }
        for text in ["?", "??? Live", "锟斤拷 Live", "!!!", ""] {
            XCTAssertEqual(MetadataTextRepair.repair(text), text)
        }
    }

    @MainActor
    func testClearsPlaceholderTrackAlbum() throws {
        let schema = Schema([Track.self, Playlist.self, LibraryFolder.self])
        let config = ModelConfiguration(isStoredInMemoryOnly: true, allowsSave: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = container.mainContext
        let track = Track(title: "¸ë×Ó»ØÐýÎè", artist: "ÁÖº£", album: "?????", filePath: "/tmp/pigeon.mp3")
        context.insert(track)

        XCTAssertEqual(LibraryActions.repairMetadata([track], context: context), 1)
        XCTAssertEqual(track.title, "鸽子回旋舞")
        XCTAssertEqual(track.artist, "林海")
        XCTAssertEqual(track.album, "")
        XCTAssertEqual(track.displayAlbum, "未知专辑")
    }

    @MainActor
    func testRepairsTrackFieldsAndIsIdempotent() throws {
        let schema = Schema([Track.self, Playlist.self, LibraryFolder.self])
        let config = ModelConfiguration(isStoredInMemoryOnly: true, allowsSave: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = container.mainContext

        let track = Track(
            title: "´ðÓ¦²»°®Äã",
            artist: "Ö£ÖÐ»ù",
            album: "´ðÓ¦²»°®Äã",
            filePath: "/tmp/answer.mp3"
        )
        context.insert(track)

        XCTAssertEqual(LibraryActions.repairMetadata([track], context: context), 1)
        XCTAssertEqual(track.title, "答应不爱你")
        XCTAssertEqual(track.artist, "郑中基")
        XCTAssertEqual(track.album, "答应不爱你")
        XCTAssertEqual(LibraryActions.repairMetadata([track], context: context), 0)
    }

    @MainActor
    func testRepairsFolderTracks() throws {
        let schema = Schema([Track.self, Playlist.self, LibraryFolder.self])
        let config = ModelConfiguration(isStoredInMemoryOnly: true, allowsSave: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = container.mainContext

        let folder = LibraryFolder(path: "/tmp/music", name: "测试", sortOrder: 0)
        let track = Track(title: "´ðÓ¦²»°®Äã", filePath: "/tmp/music/answer.mp3")
        context.insert(folder)
        context.insert(track)
        track.folder = folder

        XCTAssertEqual(LibraryActions.repairMetadata(in: folder, context: context), 1)
        XCTAssertEqual(track.title, "答应不爱你")
    }
}
