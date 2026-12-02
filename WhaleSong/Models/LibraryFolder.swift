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
    /// 所在卷的稳定标识（UUID / fsid）；网络卷重挂载后可能改名
    var volumeIdentifier: String?
    /// 导入时卷的根路径，例如 /Volumes/Media
    var volumeRootPath: String?
    /// 是否为网络卷（SMB / WebDAV / NFS 等）
    var isNetworkVolume: Bool = false
    /// 当前卷是否处于挂载状态
    var isVolumeMounted: Bool = true
    /// 文件夹内列表的排序偏好
    var sortKeyRaw: String?
    var sortAscending: Bool = true

    var tracks: [Track] = []

    init(
        uid: UUID = UUID(),
        path: String,
        name: String,
        addedAt: Date = .now,
        lastScanAt: Date? = nil,
        includesSubfolders: Bool = true,
        sortOrder: Int = 0,
        volumeIdentifier: String? = nil,
        volumeRootPath: String? = nil,
        isNetworkVolume: Bool = false,
        isVolumeMounted: Bool = true,
        sortKeyRaw: String? = nil,
        sortAscending: Bool = true
    ) {
        self.uid = uid
        self.path = path
        self.name = name
        self.addedAt = addedAt
        self.lastScanAt = lastScanAt
        self.includesSubfolders = includesSubfolders
        self.sortOrder = sortOrder
        self.volumeIdentifier = volumeIdentifier
        self.volumeRootPath = volumeRootPath
        self.isNetworkVolume = isNetworkVolume
        self.isVolumeMounted = isVolumeMounted
        self.sortKeyRaw = sortKeyRaw
        self.sortAscending = sortAscending
    }

    var url: URL { URL(fileURLWithPath: path, isDirectory: true) }
    var exists: Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
    }

    var trackCount: Int { tracks.count }

    /// 网络卷未挂载：文件暂时不可访问，但不应标记为丢失
    var isOffline: Bool { isNetworkVolume && !isVolumeMounted }
}
