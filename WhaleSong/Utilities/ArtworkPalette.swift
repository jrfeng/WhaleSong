import AppKit
import SwiftUI

/// 从封面里提取主色，用于「播放」界面的极光/呼吸光配色
enum ArtworkPalette {
    static let fallback: [Color] = [
        Color(red: 0.62, green: 0.35, blue: 0.95),
        Color(red: 0.30, green: 0.45, blue: 0.98),
        Color(red: 0.95, green: 0.45, blue: 0.72)
    ]

    /// 返回 3 个主色（按占比排序）；没有封面时返回默认配色
    static func palette(for data: Data?) -> [Color] {
        guard let data, let image = NSImage(data: data) else { return fallback }

        let side = 32
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: side,
            pixelsHigh: side,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return fallback }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()

        var buckets: [Int: (weight: Double, r: Double, g: Double, b: Double)] = [:]
        for y in 0..<side {
            for x in 0..<side {
                guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                var hue: CGFloat = 0
                var saturation: CGFloat = 0
                var brightness: CGFloat = 0
                var alpha: CGFloat = 0
                color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
                guard alpha > 0.5, saturation > 0.18, brightness > 0.12, brightness < 0.98 else { continue }

                let index = min(11, max(0, Int(hue * 12)))
                let weight = Double(saturation) * (1 - abs(Double(brightness) - 0.6))
                guard weight > 0.02 else { continue }

                var bucket = buckets[index] ?? (0, 0, 0, 0)
                bucket.weight += weight
                bucket.r += Double(color.redComponent) * weight
                bucket.g += Double(color.greenComponent) * weight
                bucket.b += Double(color.blueComponent) * weight
                buckets[index] = bucket
            }
        }

        let top = buckets.values
            .filter { $0.weight > 0.05 }
            .sorted { $0.weight > $1.weight }
            .prefix(3)

        guard !top.isEmpty else { return fallback }

        var colors: [Color] = top.map { bucket in
            let weight = max(bucket.weight, 0.0001)
            return Color(
                red: bucket.r / weight,
                green: bucket.g / weight,
                blue: bucket.b / weight
            )
        }
        while colors.count < 3 {
            colors.append(fallback[colors.count % fallback.count])
        }
        return colors
    }
}

/// 「首字符 + 渐变背景」占位图的颜色与文字，供封面视图和播放界面共用
enum ArtworkPlaceholder {
    /// 由标题/专辑名散列出的稳定配色（3 个颜色，与播放界面的极光取色一致）
    static func colors(for seed: String) -> [Color] {
        let hue = hue(for: seed)
        return [
            Color(hue: hue, saturation: 0.52, brightness: 0.84),
            Color(hue: (hue + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.64, brightness: 0.58),
            Color(hue: (hue + 0.16).truncatingRemainder(dividingBy: 1), saturation: 0.55, brightness: 0.70)
        ]
    }

    /// 占位图上的首字符；没有名字时返回 nil（回退到音符图标）
    static func initial(for seed: String) -> String? {
        let trimmed = seed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return nil }
        return String(first).uppercased()
    }

    private static func hue(for seed: String) -> Double {
        var hash: UInt64 = 5381
        for scalar in seed.unicodeScalars {
            hash = (hash &* 33) &+ UInt64(scalar.value)
        }
        return Double(hash % 360) / 360
    }
}
