import Foundation
import SwiftData

/// 一首曲目：文件路径 + 元数据 + 播放统计 + 收藏状态
@Model
final class Track {
    @Attribute(.unique) var uid: UUID   // 稳定标识，歌单按它引用曲目
    var title: String
    var artist: String
    var album: String
    var genre: String
    var composer: String
    var year: Int
    var trackNumber: Int
    var discNumber: Int
    var duration: Double          // 秒
    var fileSize: Int            // 字节
    var fileFormat: String       // mp3 / flac / ...
    var sampleRate: Int          // Hz
    var channels: Int
    var bitrate: Int             // kbps，按 文件大小/时长 估算
    var filePath: String
    var isFavorite: Bool
    var playCount: Int
    var lastPlayedAt: Date?
    var addedAt: Date
    var isMissing: Bool          // 文件已被删除/移动
    var artworkData: Data?       // 封面缩略图（JPEG）

    @Relationship(deleteRule: .nullify, inverse: \LibraryFolder.tracks)
    var folder: LibraryFolder?

    init(
        uid: UUID = UUID(),
        title: String,
        artist: String = "",
        album: String = "",
        genre: String = "",
        composer: String = "",
        year: Int = 0,
        trackNumber: Int = 0,
        discNumber: Int = 0,
        duration: Double = 0,
        fileSize: Int = 0,
        fileFormat: String = "",
        sampleRate: Int = 0,
        channels: Int = 0,
        bitrate: Int = 0,
        filePath: String,
        isFavorite: Bool = false,
        playCount: Int = 0,
        lastPlayedAt: Date? = nil,
        addedAt: Date = .now,
        isMissing: Bool = false,
        artworkData: Data? = nil
    ) {
        self.uid = uid
        self.title = title
        self.artist = artist
        self.album = album
        self.genre = genre
        self.composer = composer
        self.year = year
        self.trackNumber = trackNumber
        self.discNumber = discNumber
        self.duration = duration
        self.fileSize = fileSize
        self.fileFormat = fileFormat
        self.sampleRate = sampleRate
        self.channels = channels
        self.bitrate = bitrate
        self.filePath = filePath
        self.isFavorite = isFavorite
        self.playCount = playCount
        self.lastPlayedAt = lastPlayedAt
        self.addedAt = addedAt
        self.isMissing = isMissing
        self.artworkData = artworkData
    }

    var fileURL: URL { URL(fileURLWithPath: filePath) }
    var fileName: String { fileURL.lastPathComponent }
    var exists: Bool { FileManager.default.fileExists(atPath: filePath) }

    /// 元数据缺失时回退到文件名
    var displayTitle: String { title.isEmpty ? fileName : title }
    var displayArtist: String { artist.isEmpty ? String(localized: "未知艺术家") : artist }
    var displayAlbum: String { album.isEmpty ? String(localized: "未知专辑") : album }

    /// 没有封面时占位图的种子：优先用专辑名，让同一张专辑共享首字母和背景色
    var artworkSeed: String { album.isEmpty ? displayTitle : album }

    /// 质量描述，例如「FLAC · 44.1 kHz · 2 ch · 980 kbps」
    var qualityDescription: String {
        var parts: [String] = []
        if !fileFormat.isEmpty { parts.append(fileFormat.uppercased()) }
        if sampleRate > 0 { parts.append(NumberFormatting.sampleRate(sampleRate)) }
        if channels > 0 {
            parts.append(channels == 2
                         ? String(localized: "立体声")
                         : channels == 1 ? String(localized: "单声道") : String(localized: "\(channels) 声道"))
        }
        if bitrate > 0 { parts.append("\(bitrate) kbps") }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    var durationText: String { TimeFormatting.string(duration) }
}
