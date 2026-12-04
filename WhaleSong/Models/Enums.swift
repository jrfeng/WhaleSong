import Foundation
import SwiftData

/// 侧边栏的“资料库”智能视图
enum LibraryFilter: String, CaseIterable, Identifiable, Hashable {
    case all
    case favorites
    case recent
    case mostPlayed
    case albums
    case artists

    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: String(localized: "全部曲目")
        case .favorites: String(localized: "我的收藏")
        case .recent: String(localized: "最近添加")
        case .mostPlayed: String(localized: "最常播放")
        case .albums: String(localized: "sidebar.albums")
        case .artists: String(localized: "sidebar.artists")
        }
    }

    var symbol: String {
        switch self {
        case .all: "music.note.list"
        case .favorites: "heart.fill"
        case .recent: "clock.arrow.circlepath"
        case .mostPlayed: "chart.bar.fill"
        case .albums: "square.stack"
        case .artists: "person"
        }
    }

    /// 内存版筛选（列表已取到内存时用，语义与 predicate 一致）
    func matches(_ track: Track) -> Bool {
        switch self {
        case .all: true
        case .favorites: track.isFavorite
        case .recent: track.addedAt > Self.recentCutoff
        case .mostPlayed: track.playCount > 0
        case .albums, .artists: false
        }
    }

    static let recentCutoff = Calendar.current.date(byAdding: .day, value: -30, to: .now) ?? .now
}

/// 列表排序方式
enum TrackSortKey: String, CaseIterable, Identifiable, Hashable {
    case title
    case artist
    case album
    case addedAt
    case duration
    case playCount
    case fileFormat

    var id: String { rawValue }

    var label: String {
        switch self {
        case .title: String(localized: "标题")
        case .artist: String(localized: "艺术家")
        case .album: String(localized: "专辑")
        case .addedAt: String(localized: "添加时间")
        case .duration: String(localized: "时长")
        case .playCount: String(localized: "播放次数")
        case .fileFormat: String(localized: "格式")
        }
    }

    /// 生成比较函数；中文标题按 localizedStandardCompare 排序
    func isOrderedBefore(_ lhs: Track, _ rhs: Track, ascending: Bool) -> Bool {
        let result: Bool
        switch self {
        case .title:
            result = lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        case .artist:
            result = lhs.artist.localizedStandardCompare(rhs.artist) == .orderedAscending
        case .album:
            result = lhs.album.localizedStandardCompare(rhs.album) == .orderedAscending
        case .addedAt:
            result = lhs.addedAt < rhs.addedAt
        case .duration:
            result = lhs.duration < rhs.duration
        case .playCount:
            result = lhs.playCount < rhs.playCount
        case .fileFormat:
            result = lhs.fileFormat.localizedStandardCompare(rhs.fileFormat) == .orderedAscending
        }
        return ascending ? result : !result
    }
}

/// 播放列表的循环模式
enum RepeatMode: String, CaseIterable, Identifiable, Hashable {
    case none
    case all
    case one

    var id: String { rawValue }

    var label: String {
        switch self {
        case .none: String(localized: "不循环")
        case .all: String(localized: "列表循环")
        case .one: String(localized: "单曲循环")
        }
    }

    var symbol: String {
        switch self {
        case .none, .all: "repeat"
        case .one: "repeat.1"
        }
    }
}

/// 播放界面频谱显示的频率范围
enum SpectrumFrequencyRange: String, CaseIterable, Identifiable, Hashable {
    case full = "20-20000"
    case wide = "40-16000"
    case recommended = "40-14000"
    case focused = "40-12000"
    case compact = "40-10000"

    static let defaultsKey = "spectrum.frequencyRange"
    static let defaultValue: Self = .recommended

    var id: String { rawValue }

    var low: Double {
        switch self {
        case .full: 20
        default: 40
        }
    }

    var high: Double {
        switch self {
        case .full: 20000
        case .wide: 16000
        case .recommended: 14000
        case .focused: 12000
        case .compact: 10000
        }
    }

    /// 数字范围不翻译，避免各语言出现不同的单位写法。
    var label: String {
        "\(Int(low)) Hz – \(Int(high / 1000)) kHz"
    }

    static var current: Self {
        let raw = UserDefaults.standard.string(forKey: defaultsKey) ?? ""
        return Self(rawValue: raw) ?? defaultValue
    }
}

/// 侧边栏的选中项
enum SidebarSelection: Hashable, Identifiable {
    case library(LibraryFilter)
    case album(String)
    case artist(String)
    case playlist(UUID)
    case folder(UUID)

    var id: String {
        switch self {
        case .library(let f): "library-\(f.rawValue)"
        case .album(let name): "album-\(name)"
        case .artist(let name): "artist-\(name)"
        case .playlist(let id): "playlist-\(id.uuidString)"
        case .folder(let id): "folder-\(id.uuidString)"
        }
    }
}

/// 没有内嵌封面时的占位图样式
enum ArtworkPlaceholderStyle: String, CaseIterable, Identifiable {
    case initial
    case symbol

    static let defaultsKey = "player.artworkPlaceholder"
    static let defaultStyle: ArtworkPlaceholderStyle = .initial

    var id: String { rawValue }

    var label: String {
        switch self {
        case .initial: String(localized: "首字符 + 渐变背景")
        case .symbol: String(localized: "默认图片")
        }
    }
}
