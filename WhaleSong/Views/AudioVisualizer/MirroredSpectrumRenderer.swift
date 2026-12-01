import SwiftUI

/// 镜像：以中线为轴，左右对称的柱状
struct MirroredSpectrumRenderer: SpectrumRenderer {
    func draw(context: inout GraphicsContext, size: CGSize, levels: [Float], palette: [Color]) {
        let count = levels.count
        guard count > 0 else { return }
        let gap: CGFloat = 3
        let columnWidth = max(1, (size.width / 2 - gap * CGFloat(count)) / CGFloat(count))
        let center = size.width / 2

        for index in 0..<count {
            let height = max(2, sample(levels, index: index, count: count) * size.height)
            let leftX = center - CGFloat(index + 1) * (columnWidth + gap)
            let rightX = center + CGFloat(index) * (columnWidth + gap)
            let rectY = size.height - height
            let tint = color(palette, index: index, count: count).opacity(0.92)

            for x in [leftX, rightX] {
                let rect = CGRect(x: x, y: rectY, width: columnWidth, height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(tint))
            }
        }
    }
}
