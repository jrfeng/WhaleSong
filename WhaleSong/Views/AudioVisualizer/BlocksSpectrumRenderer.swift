import SwiftUI

/// 方块：从底部堆叠的方块列
struct BlocksSpectrumRenderer: SpectrumRenderer {
    private let maxBlocks = 10

    func draw(context: inout GraphicsContext, size: CGSize, levels: [Float], palette: [Color]) {
        let count = levels.count
        guard count > 0 else { return }
        let gap: CGFloat = 3
        let columnWidth = max(1, (size.width - gap * CGFloat(count - 1)) / CGFloat(count))
        let blockGap: CGFloat = 1
        let blockHeight = max(1, (size.height - blockGap * CGFloat(maxBlocks - 1)) / CGFloat(maxBlocks))

        for index in 0..<count {
            let level = sample(levels, index: index, count: count)
            let lit = min(maxBlocks, Int((level * CGFloat(maxBlocks)).rounded()))
            let tint = color(palette, index: index, count: count)

            for block in 0..<maxBlocks {
                let rect = CGRect(
                    x: CGFloat(index) * (columnWidth + gap),
                    y: size.height - CGFloat(block + 1) * blockHeight - CGFloat(block) * blockGap,
                    width: columnWidth,
                    height: blockHeight
                )
                let fill: Color = block < lit ? tint.opacity(0.92) : Color.primary.opacity(0.06)
                context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(fill))
            }
        }
    }
}
