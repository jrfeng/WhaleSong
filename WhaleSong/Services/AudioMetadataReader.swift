import AVFoundation
import AppKit
import CoreMedia
import Foundation

/// 从音频文件解析出的元数据
struct AudioMetadata: Sendable {
    var title: String = ""
    var artist: String = ""
    var album: String = ""
    var genre: String = ""
    var composer: String = ""
    var year: Int = 0
    var trackNumber: Int = 0
    var discNumber: Int = 0
    var duration: Double = 0
    var fileSize: Int = 0
    var fileFormat: String = ""
    var sampleRate: Int = 0
    var channels: Int = 0
    var bitrate: Int = 0
    var artworkData: Data?
}

/// 扫描目录里的音频文件
enum AudioFileScanner {
    /// AVFoundation（AVAudioFile / AVAsset）在 macOS 上可解码的常见扩展名
    static let supportedExtensions: Set<String> = [
        "mp3", "mp2", "m4a", "m4b", "aac", "wav", "wave", "aif", "aiff", "aifc",
        "caf", "alac", "flac", "au", "snd", "mp4", "m4p", "act", "amr", "3gp", "sdd"
    ]

    static func isSupported(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        if name.hasPrefix("._") { return false }  // AppleDouble
        let ext = url.pathExtension.lowercased()
        return !ext.isEmpty && supportedExtensions.contains(ext)
    }

    /// 扫描目录中的音频文件，按路径排序，保证导入顺序稳定
    /// - Parameter includeSubfolders: false 时只扫描目录第一层
    static func scanAudioFiles(
        in directory: URL,
        includeHiddenFiles: Bool = false,
        includeSubfolders: Bool = true
    ) -> [URL] {
        var options: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
        if !includeHiddenFiles { options.insert(.skipsHiddenFiles) }
        if !includeSubfolders { options.insert(.skipsSubdirectoryDescendants) }
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey]
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: keys,
            options: options
        ) else { return [] }

        var found: [URL] = []
        for case let fileURL as URL in enumerator {
            let values = try? fileURL.resourceValues(forKeys: Set(keys))
            if values?.isDirectory == true { continue }
            if isSupported(fileURL) { found.append(fileURL) }
        }
        return found.sorted { $0.path < $1.path }
    }
}

extension AudioFileScanner {
    /// 目录下「第一层子文件夹里含有音频」的那些子文件夹，按路径排序
    static func subfoldersWithAudio(in directory: URL, includeHiddenFiles: Bool = false) -> [URL] {
        var options: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
        if !includeHiddenFiles { options.insert(.skipsHiddenFiles) }
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: options
        ) else { return [] }

        let base = directory.standardizedFileURL
        var names: Set<String> = []
        for case let fileURL as URL in enumerator {
            if (try? fileURL.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { continue }
            guard isSupported(fileURL) else { continue }
            let path = fileURL.standardizedFileURL.path
            guard path.hasPrefix(base.path + "/") else { continue }
            let components = path.dropFirst(base.path.count + 1).split(separator: "/")
            if components.count >= 2 { names.insert(String(components[0])) }
        }
        return names.sorted().map { base.appendingPathComponent($0, isDirectory: true) }
    }

    /// 数量版本，用于导入前判断是否需要询问
    static func subfolderCountWithAudio(in directory: URL, includeHiddenFiles: Bool = false) -> Int {
        subfoldersWithAudio(in: directory, includeHiddenFiles: includeHiddenFiles).count
    }
}

/// 读取音频文件的标签与格式信息
enum AudioMetadataReader {
    enum TitleReadResult {
        case title(String)
        case noTitle
        case failed
    }

    /// 只读取标题，供文件信息窗口在后台刷新；不解析封面、格式或文件属性。
    static func readTitleResult(url: URL) async -> TitleReadResult {
        guard AudioFileScanner.isSupported(url) else { return .noTitle }
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: false])
        do {
            let items = try await asset.load(.metadata)
            for item in items where item.commonKey == .commonKeyTitle {
                guard let value = try? await item.load(.value) as? String else { continue }
                let title = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !title.isEmpty { return .title(title) }
            }
            return .noTitle
        } catch {
            return .failed
        }
    }

    static func read(url: URL) async -> AudioMetadata? {
        guard AudioFileScanner.isSupported(url) else { return nil }

        var meta = AudioMetadata()
        meta.fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0

        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let seconds = (try? await asset.load(.duration))?.seconds ?? 0
        if seconds.isFinite && seconds > 0 { meta.duration = seconds }

        let items: [AVMetadataItem]
        do {
            items = try await asset.load(.metadata)
        } catch {
            items = []
        }

        // FLAC 的内嵌封面不在 AVFoundation 的 metadata 列表里，单独从 PICTURE 块读取
        if meta.artworkData == nil, url.pathExtension.lowercased() == "flac" {
            if let data = FLACArtwork.extract(from: url), !data.isEmpty {
                meta.artworkData = ArtworkProcessor.downscale(data, maxSide: 480)
            }
        }

        for item in items {
            let commonKey = item.commonKey
            let key = item.key as? AVMetadataKey
            let identifier = item.identifier

            if identifier == .commonIdentifierArtwork {
                let artwork = (try? await item.load(.dataValue)) ?? nil
                if meta.artworkData == nil, let data = artwork, !data.isEmpty {
                    meta.artworkData = ArtworkProcessor.downscale(data, maxSide: 480)
                }
                continue
            }

            let rawValue = try? await item.load(.value)
            let stringValue = (rawValue as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let numberValue = Int((try? await item.load(.numberValue))?.int32Value ?? 0)

            switch commonKey {
            case .commonKeyTitle:
                if meta.title.isEmpty { meta.title = stringValue }
            case .commonKeyArtist:
                if meta.artist.isEmpty { meta.artist = stringValue }
            case .commonKeyAlbumName:
                if meta.album.isEmpty { meta.album = stringValue }
            case .commonKeyArtwork:
                let artwork = (try? await item.load(.dataValue)) ?? nil
                if meta.artworkData == nil, let data = artwork, !data.isEmpty {
                    meta.artworkData = ArtworkProcessor.downscale(data, maxSide: 480)
                }
            case .commonKeyCreationDate:
                if meta.year == 0, let date = try? await item.load(.dateValue) {
                    meta.year = Calendar.current.component(.year, from: date)
                }
            default:
                break
            }

            if let key {
                switch key {
            case .iTunesMetadataKeyComposer, .quickTimeMetadataKeyComposer:
                if meta.composer.isEmpty { meta.composer = stringValue }
            case .iTunesMetadataKeyUserGenre, .quickTimeMetadataKeyGenre, .quickTimeUserDataKeyGenre:
                if meta.genre.isEmpty { meta.genre = stringValue }
            case .iTunesMetadataKeyTrackNumber:
                if meta.trackNumber == 0 { meta.trackNumber = numberValue }
            case .iTunesMetadataKeyDiscNumber:
                if meta.discNumber == 0 { meta.discNumber = numberValue }
            case .quickTimeMetadataKeyYear:
                if meta.year == 0 { meta.year = numberValue }
            default:
                break
                }
            }

            if meta.year == 0, commonKey == .commonKeyCreationDate, stringValue.count >= 4,
               let y = Int(stringValue.prefix(4)), (1900...2100).contains(y) {
                meta.year = y
            }
        }

        // 有些下载器把封面上传成文件的「自定义图标」（资源分支里的 icns），也取出来兜底
        if meta.artworkData == nil, let iconArt = FileIconArtwork.artworkData(from: url), !iconArt.isEmpty {
            meta.artworkData = iconArt
        }

        // 精确的采样率与声道数：AVAudioFile 直接给出解码格式
        if let file = try? AVAudioFile(forReading: url) {
            meta.sampleRate = Int(file.fileFormat.sampleRate)
            meta.channels = Int(file.fileFormat.channelCount)
        }

        // 格式名：优先用容器里的媒体子类型，否则回退到扩展名
        meta.fileFormat = await mediaSubTypeName(asset, url: url) ?? url.pathExtension.lowercased()

        if meta.duration > 0, meta.fileSize > 0 {
            meta.bitrate = Int(Double(meta.fileSize) * 8.0 / meta.duration / 1000.0)
        }

        return meta
    }

    private static func mediaSubTypeName(_ asset: AVURLAsset, url: URL) async -> String? {
        let tracks = try? await asset.loadTracks(withMediaType: .audio)
        guard let track = tracks?.first else { return nil }
        let descriptions = try? await track.load(.formatDescriptions)
        guard let description = descriptions?.first else { return nil }
        let subType = CMFormatDescriptionGetMediaSubType(description)
        let code = String(
            bytes: [UInt8(subType >> 24 & 0xFF), UInt8(subType >> 16 & 0xFF),
                    UInt8(subType >> 8 & 0xFF), UInt8(subType & 0xFF)],
            encoding: .isoLatin1
        ) ?? ""
        switch code.trimmingCharacters(in: .whitespaces) {
        case "mp3 ", "MPEG": return "mp3"
        case "flac": return "flac"
        case "alac": return "alac"
        case "aac ", "mp4a": return "aac"
        case "lpcm": return url.pathExtension.lowercased()
        case "mlpa": return "eac3"
        default: return code.trimmingCharacters(in: .whitespaces)
        }
    }
}

/// 把封面压缩到合适尺寸，避免数据库膨胀
/// FLAC 的内嵌封面存放在 PICTURE 元数据块（type 6）里，
/// AVFoundation 不会把它暴露成 metadata item，这里直接解析文件头。
enum FLACArtwork {
    static func extract(from url: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        guard let magic = try? handle.read(upToCount: 4),
              magic == Data("fLaC".utf8) else { return nil }

        for _ in 0..<128 {
            guard let headerData = try? handle.read(upToCount: 4), headerData.count == 4 else { return nil }
            let bytes = [UInt8](headerData)
            let isLast = (bytes[0] & 0x80) != 0
            let type = bytes[0] & 0x7F
            let length = (Int(bytes[1]) << 16) | (Int(bytes[2]) << 8) | Int(bytes[3])

            if type == 6, let block = try? handle.read(upToCount: length), block.count == length {
                return pictureData(from: block)
            }
            _ = try? handle.read(upToCount: length)
            if isLast || type == 127 { return nil }
        }
        return nil
    }

    /// PICTURE 块布局：type(4) + MIME 长度(4) + MIME + 描述长度(4) + 描述 + 宽高/色深/色数(16) + 数据长度(4) + 图片数据
    private static func pictureData(from block: Data) -> Data? {
        var offset = 0

        func readUInt32() -> UInt32? {
            guard offset + 4 <= block.count else { return nil }
            let value = block[offset..<(offset + 4)].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            offset += 4
            return value
        }

        guard readUInt32() != nil else { return nil }
        guard let mimeLength = readUInt32(), offset + Int(mimeLength) <= block.count else { return nil }
        offset += Int(mimeLength)
        guard let descriptionLength = readUInt32(), offset + Int(descriptionLength) <= block.count else { return nil }
        offset += Int(descriptionLength)
        for _ in 0..<4 where readUInt32() == nil { return nil }
        guard let dataLength = readUInt32(), offset + Int(dataLength) <= block.count else { return nil }
        return block.subdata(in: offset..<(offset + Int(dataLength)))
    }
}

enum ArtworkProcessor {
    static func downscale(_ data: Data, maxSide: CGFloat) -> Data {
        guard let image = NSImage(data: data) else { return data }
        return downscale(image: image, maxSide: maxSide) ?? data
    }

    /// 把 NSImage 缩成 JPEG（最长边不超过 maxSide）
    static func downscale(image: NSImage, maxSide: CGFloat) -> Data? {
        let sourceSize = image.size
        let longest = max(sourceSize.width, sourceSize.height)
        if longest <= maxSide || longest <= 0 {
            guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
            return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8])
        }

        let scale = maxSide / longest
        let targetWidth = max(1, Int(sourceSize.width * scale))
        let targetHeight = max(1, Int(sourceSize.height * scale))

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: targetWidth,
            pixelsHigh: targetHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        NSGraphicsContext.restoreGraphicsState()

        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.75])
    }
}
