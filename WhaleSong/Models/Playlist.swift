import Foundation
import SwiftData

/// 歌单：用有序的歌曲 id 列表保存顺序（SwiftData 的 to-many 关系顺序不稳定，
/// 所以这里显式维护 trackIDs，作为播放与显示的唯一顺序来源）
@Model
final class Playlist {
    @Attribute(.unique) var uid: UUID   // 稳定标识
    var name: String
    var note: String
    var createdAt: Date
    var modifiedAt: Date
    /// 歌单内歌曲的顺序，是显示、播放和导出的唯一顺序来源。
    ///
    /// SwiftData 的 `tracks` 关系不保证顺序，所以不要直接依赖或排序它；
    /// 顺序变更统一走 `append` / `remove` / `move(fromOffsets:toOffset:)`。
    var trackIDs: [UUID]
    var accentIndex: Int   // 用于封面的配色索引
    /// 侧栏「歌单」之间的排序，越小越靠前；不是歌单内歌曲顺序
    var sortOrder: Int = 0
    /// 歌单内列表的排序偏好（默认按歌单手动顺序）
    var usesDefaultOrder: Bool = true
    var sortKeyRaw: String?
    var sortAscending: Bool = true

    init(
        uid: UUID = UUID(),
        name: String,
        note: String = "",
        createdAt: Date = .now,
        modifiedAt: Date = .now,
        trackIDs: [UUID] = [],
        accentIndex: Int = 0,
        sortOrder: Int = 0,
        usesDefaultOrder: Bool = true,
        sortKeyRaw: String? = nil,
        sortAscending: Bool = true
    ) {
        self.uid = uid
        self.name = name
        self.note = note
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.trackIDs = trackIDs
        self.accentIndex = accentIndex
        self.sortOrder = sortOrder
        self.usesDefaultOrder = usesDefaultOrder
        self.sortKeyRaw = sortKeyRaw
        self.sortAscending = sortAscending
    }

    var count: Int { trackIDs.count }

    /// 追加歌曲，忽略已存在的
    func append(_ track: Track) {
        if !trackIDs.contains(track.uid) {
            trackIDs.append(track.uid)
            modifiedAt = .now
        }
    }

    func append(contentsOf tracks: [Track]) {
        for track in tracks { append(track) }
    }

    func remove(_ track: Track) {
        trackIDs.removeAll { $0 == track.uid }
        modifiedAt = .now
    }

    func move(fromOffsets: IndexSet, toOffset: Int) {
        trackIDs.move(fromOffsets: fromOffsets, toOffset: toOffset)
        modifiedAt = .now
    }

    func index(of track: Track) -> Int? { trackIDs.firstIndex(of: track.uid) }
}
