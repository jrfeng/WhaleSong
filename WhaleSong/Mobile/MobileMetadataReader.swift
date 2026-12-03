import AVFoundation
import Foundation
import UIKit

struct MobileMetadata {
    var title = ""
    var artist = ""
    var album = ""
    var genre = ""
    var composer = ""
    var year = 0
    var duration: Double = 0
    var fileSize = 0
    var fileFormat = ""
    var sampleRate = 0
    var channels = 0
    var bitrate = 0
    var artworkData: Data?
}

enum MobileMetadataReader {
    static func read(url: URL) async -> MobileMetadata {
        var meta = MobileMetadata()
        meta.fileFormat = url.pathExtension.lowercased()
        meta.fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0

        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        meta.duration = (try? await asset.load(.duration))?.seconds ?? 0
        if !meta.duration.isFinite { meta.duration = 0 }

        let items = (try? await asset.load(.metadata)) ?? []
        for item in items {
            let stringValue = ((try? await item.load(.value)) as? String) ?? ""
            switch item.commonKey {
            case .commonKeyTitle:
                if meta.title.isEmpty { meta.title = stringValue }
            case .commonKeyArtist:
                if meta.artist.isEmpty { meta.artist = stringValue }
            case .commonKeyAlbumName:
                if meta.album.isEmpty { meta.album = stringValue }
            case .commonKeyType:
                if meta.genre.isEmpty { meta.genre = stringValue }
            case .commonKeyArtwork:
                if meta.artworkData == nil,
                   let data = (try? await item.load(.dataValue)) ?? nil {
                    meta.artworkData = downscaleArtwork(data)
                }
            default:
                break
            }
        }

        if let file = try? AVAudioFile(forReading: url) {
            meta.sampleRate = Int(file.fileFormat.sampleRate)
            meta.channels = Int(file.fileFormat.channelCount)
        }
        if meta.duration > 0, meta.fileSize > 0 {
            meta.bitrate = Int(Double(meta.fileSize) * 8 / meta.duration / 1000)
        }
        return meta
    }

    private static func downscaleArtwork(_ data: Data, maxSide: CGFloat = 480) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let longest = max(image.size.width, image.size.height)
        guard longest > 0 else { return nil }
        let scale = min(1, maxSide / longest)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let rendered = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return rendered.jpegData(compressionQuality: 0.82)
    }
}
