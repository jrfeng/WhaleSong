import Foundation
import SwiftData

/// 导入过的音乐文件夹（库的来源），递归包含扫描到的曲目
@Model
final class LibraryFolder {
    @Attribute(.unique) var uid: UUID   // 稳定标识
    @Attribute(.unique) var path: String
    var name: String
    var addedAt: Date
    var lastScanAt: Date?
    /// 导入时用户是否选择包含子文件夹；重新扫描沿用这个选择
    var includesSubfolders: Bool = true
    /// 侧栏「音乐文件夹」里的排序，越小越靠前
    var sortOrder: Int = 0

    var tracks: [Track] = []

    init(
        uid: UUID = UUID(),
        path: String,
        name: String,
        addedAt: Date = .now,
        lastScanAt: Date? = nil,
        includesSubfolders: Bool = true,
        sortOrder: Int = 0
    ) {
        self.uid = uid
        self.path = path
        self.name = name
        self.addedAt = addedAt
        self.lastScanAt = lastScanAt
        self.includesSubfolders = includesSubfolders
        self.sortOrder = sortOrder
    }

    var url: URL { URL(fileURLWithPath: path, isDirectory: true) }
    var exists: Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
    }

    var trackCount: Int { tracks.count }
}
