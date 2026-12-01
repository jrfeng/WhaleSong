import SwiftUI

/// 柱状：从底部升起的圆角柱
struct BarsSpectrumRenderer: SpectrumRenderer {
    func draw(context: inout GraphicsContext, size: CGSize, levels: [Float], palette: [Color]) {
        let count = levels.count
        guard count > 0 else { return }
        let gap: CGFloat = 3
        let columnWidth = max(1, (size.width - gap * CGFloat(count - 1)) / CGFloat(count))

        for index in 0..<count {
            let height = max(2, sample(levels, index: index, count: count) * size.height)
            let rect = CGRect(
                x: CGFloat(index) * (columnWidth + gap),
                y: size.height - height,
                width: columnWidth,
                height: height
            )
            context.fill(
                Path(roundedRect: rect, cornerRadius: 2),
                with: .color(color(palette, index: index, count: count).opacity(0.92))
            )
        }
    }
}
