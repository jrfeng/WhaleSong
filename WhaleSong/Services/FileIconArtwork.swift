import AppKit
import Foundation

/// 一些下载器（如 QQ 音乐）会把专辑封面写成文件的「自定义图标」，
/// 存在资源分支（`com.apple.ResourceFork`）里的 `icns` 资源中——访达里看到的就是它。
/// 音频文件本身没有内嵌封面时，这里再把图标里的封面取出来用。
enum FileIconArtwork {
    /// 从文件的自定义图标中提取封面（已缩放到不超过 480 px 的 JPEG）
    static func artworkData(from url: URL) -> Data? {
        guard let icns = icnsData(from: url), let image = NSImage(data: icns) else { return nil }
        guard let downscaled = ArtworkProcessor.downscale(image: image, maxSide: 480) else { return nil }
        return downscaled
    }

    /// 读取资源分支，找出其中的 `icns` 数据块
    static func icnsData(from url: URL) -> Data? {
        guard let fork = resourceFork(url) else { return nil }
        return icnsData(in: fork)
    }

    /// 在资源分支原始字节里定位 `icns`（4 字节魔数 + 4 字节大端总长度）
    static func icnsData(in fork: Data) -> Data? {
        let magic = Data("icns".utf8)
        var searchStart = fork.startIndex
        while let range = fork.range(of: magic, in: searchStart..<fork.endIndex) {
            let offset = range.lowerBound
            if offset + 8 <= fork.count {
                let lengthBytes = [UInt8](fork[(offset + 4)..<(offset + 8)])
                let length = (Int(lengthBytes[0]) << 24)
                    | (Int(lengthBytes[1]) << 16)
                    | (Int(lengthBytes[2]) << 8)
                    | Int(lengthBytes[3])
                if length > 8, offset + length <= fork.count {
                    return fork.subdata(in: offset..<(offset + length))
                }
            }
            searchStart = range.upperBound
        }
        return nil
    }

    private static func resourceFork(_ url: URL) -> Data? {
        let name = "com.apple.ResourceFork"
        let path = url.path
        let size = getxattr(path, name, nil, 0, 0, 0)
        guard size > 0 else { return nil }
        var data = Data(count: size)
        let read = data.withUnsafeMutableBytes { buffer -> Int in
            guard let base = buffer.baseAddress else { return -1 }
            return getxattr(path, name, base, size, 0, 0)
        }
        guard read > 0 else { return nil }
        return data.prefix(read)
    }
}
