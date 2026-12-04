import Foundation
import XCTest
import SwiftData
@testable import WhaleSong

/// 资料库导入与元数据读取测试
@MainActor
final class LibraryImporterTests: XCTestCase {

    // MARK: - 工具

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([Track.self, Playlist.self, LibraryFolder.self])
        let config = ModelConfiguration(isStoredInMemoryOnly: true, allowsSave: true)
        return try ModelContainer(for: schema, configurations: [config])
    }

    private func fetchTracks(_ context: ModelContext) -> [Track] {
        (try? context.fetch(FetchDescriptor<Track>())) ?? []
    }

    private func fetchFolders(_ context: ModelContext) -> [LibraryFolder] {
        (try? context.fetch(FetchDescriptor<LibraryFolder>())) ?? []
    }


    // MARK: - FLAC 内嵌封面

    private func makeFLAC(picture: Data?) -> Data {
        var data = Data("fLaC".utf8)

        func appendUInt32(_ value: UInt32) {
            withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) }
        }

        // STREAMINFO（type 0，空块，非最后一块）
        data.append(contentsOf: [0x00, 0x00, 0x00, 0x00])

        if let picture {
            var block = Data()
            func appendBlockUInt32(_ value: UInt32) {
                withUnsafeBytes(of: value.bigEndian) { block.append(contentsOf: $0) }
            }
            appendBlockUInt32(3)                       // 封面类型
            appendBlockUInt32(10)                      // MIME 长度
            block.append(Data("image/jpeg".utf8))
            appendBlockUInt32(0)                       // 描述长度
            appendBlockUInt32(300)                     // 宽
            appendBlockUInt32(300)                     // 高
            appendBlockUInt32(24)                      // 色深
            appendBlockUInt32(0)                       // 色数
            appendBlockUInt32(UInt32(picture.count))   // 数据长度
            block.append(picture)

            let length = block.count
            data.append(contentsOf: [
                0x80 | 6,                              // 最后一块 + type 6
                UInt8((length >> 16) & 0xFF),
                UInt8((length >> 8) & 0xFF),
                UInt8(length & 0xFF)
            ])
            data.append(block)
        } else {
            // 只有 STREAMINFO，标为最后一块
            data = Data("fLaC".utf8)
            data.append(contentsOf: [0x80, 0x00, 0x00, 0x00])
        }
        return data
    }

    func testFLACArtworkExtraction() throws {
        let dir = try TestAudioFiles.makeTempDir()
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0xFF, 0xD9])

        let withPicture = dir.appendingPathComponent("with-picture.flac")
        try makeFLAC(picture: jpeg).write(to: withPicture)
        XCTAssertEqual(FLACArtwork.extract(from: withPicture), jpeg)

        let withoutPicture = dir.appendingPathComponent("no-picture.flac")
        try makeFLAC(picture: nil).write(to: withoutPicture)
        XCTAssertNil(FLACArtwork.extract(from: withoutPicture))

        let notFLAC = dir.appendingPathComponent("not-a.flac")
        try Data("RIFF....WAVE".utf8).write(to: notFLAC)
        XCTAssertNil(FLACArtwork.extract(from: notFLAC))
    }


    // MARK: - 文件自定义图标里的封面

    private func makeFork(icns: Data?) -> Data {
        var fork = Data(repeating: 0, count: 64)
        if let icns {
            fork.append(icns)
        }
        return fork
    }

    func testFileIconICNSScanning() {
        let payload = Data([0x69, 0x63, 0x6E, 0x73, 0, 0, 0, 16, 1, 2, 3, 4, 5, 6, 7, 8])
        XCTAssertEqual(FileIconArtwork.icnsData(in: makeFork(icns: payload)), payload)

        XCTAssertNil(FileIconArtwork.icnsData(in: makeFork(icns: nil)))
        XCTAssertNil(FileIconArtwork.icnsData(in: Data([0x69, 0x63, 0x6E, 0x73, 0, 0, 0, 0])))
    }

    func testFileIconArtworkFromQQMusicIfPresent() throws {
        let folder = URL(fileURLWithPath: "/Users/jrfeng/Music/QQ音乐")
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        guard let sample = files.first(where: { $0.pathExtension.lowercased() == "flac" }) else {
            throw XCTSkip("本机没有 QQ音乐 示例文件")
        }
        let artwork = FileIconArtwork.artworkData(from: sample)
        XCTAssertNotNil(artwork, "应能从资源分支图标里取到封面")
        if let artwork {
            XCTAssertEqual([UInt8](artwork.prefix(2)), [0xFF, 0xD8], "应被压成 JPEG")
        }
    }


    // MARK: - 封面配色

    func testArtworkPaletteExtractsDominantColors() throws {
        let side = 64.0
        let image = NSImage(size: NSSize(width: side, height: side))
        image.lockFocus()
        NSColor.systemRed.setFill()
        NSRect(x: 0, y: 0, width: side / 2, height: side).fill()
        NSColor.systemBlue.setFill()
        NSRect(x: side / 2, y: 0, width: side / 2, height: side).fill()
        image.unlockFocus()

        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            XCTFail("无法生成测试图片")
            return
        }

        let colors = ArtworkPalette.palette(for: png)
        XCTAssertEqual(colors.count, 3)

        let rgb = colors.compactMap { NSColor($0).usingColorSpace(.deviceRGB) }
        XCTAssertEqual(rgb.count, 3)
        let hasRed = rgb.contains { $0.redComponent > 0.5 && $0.blueComponent < 0.5 }
        let hasBlue = rgb.contains { $0.blueComponent > 0.5 && $0.redComponent < 0.5 }
        XCTAssertTrue(hasRed, "应包含红色系主色")
        XCTAssertTrue(hasBlue, "应包含蓝色系主色")
    }

    func testArtworkPaletteFallsBackWithoutImage() {
        XCTAssertEqual(ArtworkPalette.palette(for: nil).count, 3)
        XCTAssertEqual(ArtworkPalette.palette(for: Data("not an image".utf8)).count, 3)
    }

    // MARK: - 测试

    func testScanRecognizesSupportedFiles() throws {
        let dir = try TestAudioFiles.makeTempDir()
        try TestAudioFiles.writeWAV(to: dir.appendingPathComponent("song.wav"), seconds: 1, sampleRate: 44100, channels: 1)
        try TestAudioFiles.writeWAV(to: dir.appendingPathComponent("._song.wav"), seconds: 1, sampleRate: 44100, channels: 1)
        try "not audio".write(to: dir.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)

        let files = AudioFileScanner.scanAudioFiles(in: dir, includeHiddenFiles: true)
        XCTAssertEqual(files.count, 1, "AppleDouble 文件（._song.wav）应始终被跳过")
        XCTAssertFalse(files.contains { $0.lastPathComponent == "._song.wav" })

        let visible = AudioFileScanner.scanAudioFiles(in: dir, includeHiddenFiles: false)
        XCTAssertFalse(visible.contains { $0.lastPathComponent == "._song.wav" }, "默认应跳过 ._ 开头的 AppleDouble 文件")

        XCTAssertTrue(AudioFileScanner.isSupported(URL(fileURLWithPath: "/x/歌曲.MP3")))
        XCTAssertFalse(AudioFileScanner.isSupported(URL(fileURLWithPath: "/x/video.mp4z")))
    }

    func testScanCanSkipSubfolders() throws {
        let dir = try TestAudioFiles.makeTempDir()
        try TestAudioFiles.writeWAV(to: dir.appendingPathComponent("top.wav"), seconds: 1, sampleRate: 44100, channels: 1)
        let sub = dir.appendingPathComponent("sub", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try TestAudioFiles.writeWAV(to: sub.appendingPathComponent("inner.wav"), seconds: 1, sampleRate: 44100, channels: 1)

        XCTAssertEqual(AudioFileScanner.scanAudioFiles(in: dir, includeHiddenFiles: true).count, 2)
        XCTAssertEqual(AudioFileScanner.scanAudioFiles(in: dir, includeHiddenFiles: true, includeSubfolders: false).count, 1)
        XCTAssertEqual(AudioFileScanner.subfolderCountWithAudio(in: dir, includeHiddenFiles: true), 1)
    }

    func testImportWithoutSubfoldersSkipsNestedFiles() async throws {
        let dir = try TestAudioFiles.makeTempDir()
        try TestAudioFiles.writeWAV(to: dir.appendingPathComponent("top.wav"), seconds: 1, sampleRate: 44100, channels: 1)
        let sub = dir.appendingPathComponent("sub", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try TestAudioFiles.writeWAV(to: sub.appendingPathComponent("inner.wav"), seconds: 1, sampleRate: 44100, channels: 1)

        let container = try makeContainer()
        let context = container.mainContext
        let importer = LibraryImporter(context: context)

        let added = await importer.importFolders([dir], includeSubfolders: false)
        XCTAssertEqual(added, 1, "选择不含子文件夹时只导入第一层")
        XCTAssertEqual(fetchTracks(context).count, 1)
        XCTAssertEqual(fetchFolders(context).first?.includesSubfolders, false)

        // 重新扫描沿用导入时的选择，不会把子文件夹里的音轨加进来
        let folder = fetchFolders(context)[0]
        let rescanned = await importer.rescan(folder: folder)
        XCTAssertEqual(rescanned, 0)
        XCTAssertEqual(fetchTracks(context).count, 1)
    }

    func testImportedFoldersGetIncreasingSortOrder() async throws {
        let first = try TestAudioFiles.makeTempDir()
        let second = try TestAudioFiles.makeTempDir()
        try TestAudioFiles.writeWAV(to: first.appendingPathComponent("a.wav"), seconds: 1, sampleRate: 44100, channels: 1)
        try TestAudioFiles.writeWAV(to: second.appendingPathComponent("b.wav"), seconds: 1, sampleRate: 44100, channels: 1)

        let container = try makeContainer()
        let context = container.mainContext
        let importer = LibraryImporter(context: context)

        _ = await importer.importFolders([first], includeSubfolders: false)
        _ = await importer.importFolders([second], includeSubfolders: false)

        let folders = fetchFolders(context).sorted { $0.sortOrder < $1.sortOrder }
        XCTAssertEqual(folders.count, 2)
        XCTAssertEqual(folders[0].sortOrder, 0)
        XCTAssertEqual(folders[1].sortOrder, 1)
        XCTAssertEqual(folders[0].name, first.lastPathComponent)
        XCTAssertEqual(folders[1].name, second.lastPathComponent)
    }

    func testSplitImportCreatesFolderPerSubfolder() async throws {
        let dir = try TestAudioFiles.makeTempDir()
        try TestAudioFiles.writeWAV(to: dir.appendingPathComponent("top.wav"), seconds: 1, sampleRate: 44100, channels: 1)

        let albumA = dir.appendingPathComponent("Album A", isDirectory: true)
        let disc2 = albumA.appendingPathComponent("CD2", isDirectory: true)
        let albumB = dir.appendingPathComponent("Album B", isDirectory: true)
        let empty = dir.appendingPathComponent("Empty", isDirectory: true)
        for sub in [albumA, disc2, albumB, empty] {
            try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        }
        try TestAudioFiles.writeWAV(to: albumA.appendingPathComponent("a1.wav"), seconds: 1, sampleRate: 44100, channels: 1)
        try TestAudioFiles.writeWAV(to: disc2.appendingPathComponent("a2.wav"), seconds: 1, sampleRate: 44100, channels: 1)
        try TestAudioFiles.writeWAV(to: albumB.appendingPathComponent("b1.wav"), seconds: 1, sampleRate: 44100, channels: 1)

        let container = try makeContainer()
        let context = container.mainContext
        let importer = LibraryImporter(context: context)

        let added = await importer.performImport([dir], includeSubfolders: true, splitSubfolders: true)
        XCTAssertEqual(added, 4, "根目录 1 首 + 两个子文件夹 3 首")

        let folders = fetchFolders(context)
        XCTAssertEqual(Set(folders.map(\.name)), [dir.lastPathComponent, "Album A", "Album B"], "空文件夹不应建条目")
        let counts = Dictionary(uniqueKeysWithValues: folders.map { ($0.name, $0.trackCount) })
        XCTAssertEqual(counts[dir.lastPathComponent], 1, "根文件夹只收自己的歌")
        XCTAssertEqual(counts["Album A"], 2, "子文件夹递归包含 CD2")
        XCTAssertEqual(counts["Album B"], 1)
        XCTAssertEqual(folders.first { $0.name == "Album A" }?.includesSubfolders, true)
        XCTAssertEqual(folders.first { $0.name == dir.lastPathComponent }?.includesSubfolders, false)
    }

    func testMergeImportKeepsSingleFolder() async throws {
        let dir = try TestAudioFiles.makeTempDir()
        try TestAudioFiles.writeWAV(to: dir.appendingPathComponent("top.wav"), seconds: 1, sampleRate: 44100, channels: 1)
        let sub = dir.appendingPathComponent("sub", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try TestAudioFiles.writeWAV(to: sub.appendingPathComponent("inner.wav"), seconds: 1, sampleRate: 44100, channels: 1)

        let container = try makeContainer()
        let context = container.mainContext
        let importer = LibraryImporter(context: context)

        let added = await importer.performImport([dir], includeSubfolders: true, splitSubfolders: false)
        XCTAssertEqual(added, 2)
        XCTAssertEqual(fetchFolders(context).count, 1, "合并模式下只建一个文件夹")
        XCTAssertEqual(fetchFolders(context).first?.includesSubfolders, true)
    }

    func testImportFolderCreatesTracksAndFolder() async throws {
        let dir = try TestAudioFiles.makeTempDir()
        try TestAudioFiles.writeWAV(to: dir.appendingPathComponent("alpha.wav"), seconds: 2, sampleRate: 44100, channels: 2)
        try TestAudioFiles.writeWAV(to: dir.appendingPathComponent("beta.wav"), seconds: 1, sampleRate: 48000, channels: 1)

        let container = try makeContainer()
        let context = container.mainContext
        let importer = LibraryImporter(context: context)

        let added = await importer.importFolders([dir], includeSubfolders: true)
        XCTAssertEqual(added, 2)

        let tracks = fetchTracks(context)
        XCTAssertEqual(tracks.count, 2)
        let folders = fetchFolders(context)
        XCTAssertEqual(folders.count, 1)
        XCTAssertEqual(folders[0].trackCount, 2)
        XCTAssertEqual(folders[0].path, importerCanonical(dir))
        XCTAssertNotNil(folders[0].lastScanAt)

        // 曲目与文件夹的关联
        for track in tracks {
            XCTAssertEqual(track.folder?.path, importerCanonical(dir))
            XCTAssertEqual(track.displayTitle, track.fileName, "无标签时标题回退到文件名")
        }
    }

    func testImportIsIdempotent() async throws {
        let dir = try TestAudioFiles.makeTempDir()
        try TestAudioFiles.writeWAV(to: dir.appendingPathComponent("only.wav"), seconds: 1, sampleRate: 44100, channels: 1)

        let container = try makeContainer()
        let context = container.mainContext
        let importer = LibraryImporter(context: context)

        _ = await importer.importFolders([dir], includeSubfolders: true)
        let second = await importer.importFolders([dir], includeSubfolders: true)
        XCTAssertEqual(second, 0, "同一文件夹重复导入不应新增曲目")
        XCTAssertEqual(fetchTracks(context).count, 1)
        XCTAssertEqual(fetchFolders(context).count, 1)
    }

    func testRescanAddsNewFiles() async throws {
        let dir = try TestAudioFiles.makeTempDir()
        try TestAudioFiles.writeWAV(to: dir.appendingPathComponent("first.wav"), seconds: 1, sampleRate: 44100, channels: 1)

        let container = try makeContainer()
        let context = container.mainContext
        let importer = LibraryImporter(context: context)

        _ = await importer.importFolders([dir], includeSubfolders: true)
        try TestAudioFiles.writeWAV(to: dir.appendingPathComponent("second.wav"), seconds: 1, sampleRate: 44100, channels: 1)

        let folder = fetchFolders(context)[0]
        let added = await importer.rescan(folder: folder)
        XCTAssertEqual(added, 1)
        XCTAssertEqual(fetchTracks(context).count, 2)
        XCTAssertEqual(folder.trackCount, 2)
    }

    func testMetadataReaderReadsWAV() async throws {
        let dir = try TestAudioFiles.makeTempDir()
        let url = dir.appendingPathComponent("tone.wav")
        try TestAudioFiles.writeWAV(to: url, seconds: 1.5, sampleRate: 44100, channels: 1)

        let meta = await AudioMetadataReader.read(url: url)
        XCTAssertNotNil(meta)
        guard let meta else { return }

        XCTAssertEqual(meta.duration, 1.5, accuracy: 0.05)
        XCTAssertEqual(meta.sampleRate, 44100)
        XCTAssertEqual(meta.channels, 1)
        XCTAssertFalse(meta.fileFormat.isEmpty)
        XCTAssertTrue(meta.title.isEmpty, "无标签时元数据标题为空，由 Track.displayTitle 回退到文件名")
        let preview = Track(title: meta.title, filePath: url.path)
        XCTAssertEqual(preview.displayTitle, "tone.wav")
        XCTAssertGreaterThan(meta.fileSize, 0)
    }

    func testMissingStatusRefresh() async throws {
        let dir = try TestAudioFiles.makeTempDir()
        let url = dir.appendingPathComponent("ghost.wav")
        try TestAudioFiles.writeWAV(to: url, seconds: 1, sampleRate: 44100, channels: 1)

        let container = try makeContainer()
        let context = container.mainContext
        let importer = LibraryImporter(context: context)
        _ = await importer.importFolders([dir], includeSubfolders: true)

        try FileManager.default.removeItem(at: url)
        await importer.refreshMissingStatus()

        let track = fetchTracks(context)[0]
        XCTAssertTrue(track.isMissing, "文件被删除后应标记为丢失")
    }

    func testOfflineNetworkVolumeDoesNotMarkMissing() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        let folder = LibraryFolder(
            path: "/Volumes/Offline/Music",
            name: "Offline",
            isNetworkVolume: true,
            isVolumeMounted: false
        )
        context.insert(folder)
        let track = Track(title: "x", filePath: "/Volumes/Offline/Music/x.flac")
        track.folder = folder
        context.insert(track)

        let importer = LibraryImporter(context: context)
        await importer.refreshMissingStatus()
        XCTAssertFalse(track.isMissing, "网络卷未挂载时不应标记为丢失")

        folder.isVolumeMounted = true
        await importer.refreshMissingStatus()
        XCTAssertTrue(track.isMissing, "卷已挂载但文件不存在时应标记为丢失")
    }

    func testLegacyVolumeFolderIsTreatedAsUnmounted() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        let folder = LibraryFolder(path: "/Volumes/LegacyNAS/Music", name: "LegacyNAS")
        context.insert(folder)
        let track = Track(title: "legacy", filePath: "/Volumes/LegacyNAS/Music/legacy.flac")
        track.folder = folder
        context.insert(track)

        let importer = LibraryImporter(context: context)
        await importer.refreshMissingStatus()

        XCTAssertTrue(folder.isNetworkVolume, "旧版 /Volumes 路径应识别为卷")
        XCTAssertFalse(folder.isVolumeMounted)
        XCTAssertFalse(track.isMissing, "卷未挂载时不应标记丢失")
    }

    func testVolumePathRemap() {
        XCTAssertEqual(
            VolumeLocator.remap(
                path: "/Volumes/Media/Music/a.flac",
                from: "/Volumes/Media",
                to: "/Volumes/Media-1"
            ),
            "/Volumes/Media-1/Music/a.flac"
        )
        XCTAssertNil(VolumeLocator.remap(
            path: "/Users/me/Music/a.flac",
            from: "/Volumes/Media",
            to: "/Volumes/Media-1"
        ))
    }

    /// 与 LibraryImporter 一致的路径规范化，便于断言
    private func importerCanonical(_ url: URL) -> String {
        URL(fileURLWithPath: url.path).resolvingSymlinksInPath().path
    }

    func testRescanClearsMissingStatusWhenFileReturns() async throws {
        let dir = try TestAudioFiles.makeTempDir()
        let file = dir.appendingPathComponent("returns.wav")
        try TestAudioFiles.writeWAV(to: file, seconds: 1, sampleRate: 44100, channels: 1)
        let container = try makeContainer()
        let context = container.mainContext
        let importer = LibraryImporter(context: context)
        _ = await importer.importFolders([dir], includeSubfolders: true)
        let folder = fetchFolders(context)[0]
        let track = fetchTracks(context)[0]

        let away = try TestAudioFiles.makeTempDir().appendingPathComponent("returns.wav")
        try FileManager.default.moveItem(at: file, to: away)
        await importer.refreshMissingStatus()
        XCTAssertTrue(track.isMissing)

        try FileManager.default.moveItem(at: away, to: file)
        _ = await importer.rescan(folder: folder)
        XCTAssertFalse(track.isMissing, "文件回来后 rescan 应清除丢失状态")
    }

    func testDeletedMissingTrackIsRereadWhenFileReturns() async throws {
        let dir = try TestAudioFiles.makeTempDir()
        let file = dir.appendingPathComponent("again.wav")
        try TestAudioFiles.writeWAV(to: file, seconds: 1, sampleRate: 44100, channels: 1)
        let container = try makeContainer()
        let context = container.mainContext
        let importer = LibraryImporter(context: context)
        _ = await importer.importFolders([dir], includeSubfolders: true)
        let folder = fetchFolders(context)[0]
        let track = fetchTracks(context)[0]

        let away = try TestAudioFiles.makeTempDir().appendingPathComponent("again.wav")
        try FileManager.default.moveItem(at: file, to: away)
        await importer.refreshMissingStatus()
        LibraryActions.deleteTracks([track], context: context)
        XCTAssertTrue(fetchTracks(context).isEmpty)

        try FileManager.default.moveItem(at: away, to: file)
        _ = await importer.rescan(folder: folder)
        let reread = fetchTracks(context)
        XCTAssertEqual(reread.count, 1)
        XCTAssertFalse(reread[0].isMissing, "删除后重新扫描的新记录不应是丢失状态")
    }


    func testFolderPredicateFiltersTracks() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let folder = LibraryFolder(path: "/tmp/folder-filter", name: "Filter")
        context.insert(folder)
        let inside = Track(title: "inside", filePath: "/tmp/folder-filter/inside.wav")
        inside.folder = folder
        context.insert(inside)
        let outside = Track(title: "outside", filePath: "/tmp/outside.wav")
        context.insert(outside)
        try context.save()

        let folderID = folder.uid
        let fetched = try context.fetch(FetchDescriptor<Track>(
            predicate: #Predicate<Track> { $0.folder?.uid == folderID }
        ))
        XCTAssertEqual(fetched.map(\.uid), [inside.uid])
    }

}
