import Darwin
import Foundation

/// 已挂载的卷
struct MountedVolume: Equatable {
    let url: URL
    let name: String
    let identifier: String
    let isLocal: Bool
}

/// 识别文件夹所在的卷，并在卷名变化（如 /Volumes/Media -> /Volumes/Media-1）时重映射路径
enum VolumeLocator {
    static func mountedVolumes() -> [MountedVolume] {
        let keys: Set<URLResourceKey> = [
            .volumeUUIDStringKey, .volumeIsLocalKey, .volumeNameKey
        ]
        let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: Array(keys),
            options: [.skipHiddenVolumes]
        ) ?? []
        return urls.compactMap { url -> MountedVolume? in
            guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
            let root = volumeRoot(for: url) ?? url
            let name = values.volumeName ?? url.lastPathComponent
            let identifier = values.volumeUUIDString
                ?? fsid(for: root)
                ?? "name:\(name)"
            return MountedVolume(
                url: root,
                name: name,
                identifier: identifier,
                isLocal: values.volumeIsLocal ?? true
            )
        }
    }

    static func info(for url: URL) -> (identifier: String?, root: URL?, isLocal: Bool) {
        let keys: Set<URLResourceKey> = [.volumeUUIDStringKey, .volumeIsLocalKey, .volumeNameKey]
        guard let values = try? url.resourceValues(forKeys: keys) else {
            return (nil, nil, true)
        }
        let root = volumeRoot(for: url)
        let identifier = values.volumeUUIDString
            ?? root.flatMap(fsid(for:))
            ?? root.map { "name:\($0.lastPathComponent)" }
        return (identifier, root, values.volumeIsLocal ?? true)
    }

    /// 把旧卷根路径下的路径替换成新卷根路径
    static func remap(path: String, from oldRoot: String, to newRoot: String) -> String? {
        guard path == oldRoot || path.hasPrefix(oldRoot + "/") else { return nil }
        return newRoot + String(path.dropFirst(oldRoot.count))
    }

    private static func volumeRoot(for url: URL) -> URL? {
        var fileSystem = statfs()
        guard statfs(url.path, &fileSystem) == 0 else { return nil }
        let path = withUnsafeBytes(of: &fileSystem.f_mntonname) { raw -> String in
            guard let base = raw.bindMemory(to: CChar.self).baseAddress else { return "/" }
            return String(cString: base)
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    private static func fsid(for url: URL) -> String? {
        var fileSystem = statfs()
        guard statfs(url.path, &fileSystem) == 0 else { return nil }
        return "fsid:\(fileSystem.f_fsid.val.0)-\(fileSystem.f_fsid.val.1)"
    }
}
