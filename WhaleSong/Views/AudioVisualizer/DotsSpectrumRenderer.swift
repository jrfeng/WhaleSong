import SwiftUI

/// 圆点：每列自下而上的圆点，点亮数量跟随电平
struct DotsSpectrumRenderer: SpectrumRenderer {
    private let maxDots = 8

    func draw(context: inout GraphicsContext, size: CGSize, levels: [Float], palette: [Color]) {
        let count = levels.count
        guard count > 0 else { return }
        let gap: CGFloat = 3
        let columnWidth = max(1, (size.width - gap * CGFloat(count - 1)) / CGFloat(count))
        let dotGap: CGFloat = 2
        let dotSize = max(1, min(columnWidth, (size.height - dotGap * CGFloat(maxDots - 1)) / CGFloat(maxDots)))

        for index in 0..<count {
            let level = sample(levels, index: index, count: count)
            let lit = min(maxDots, Int((level * CGFloat(maxDots)).rounded()))
            let tint = color(palette, index: index, count: count)

            for dot in 0..<maxDots {
                let rect = CGRect(
                    x: CGFloat(index) * (columnWidth + gap) + (columnWidth - dotSize) / 2,
                    y: size.height - CGFloat(dot + 1) * dotSize - CGFloat(dot) * dotGap,
                    width: dotSize,
                    height: dotSize
                )
                let fill: Color = dot < lit ? tint.opacity(0.92) : Color.primary.opacity(0.06)
                context.fill(Path(ellipseIn: rect), with: .color(fill))
            }
        }
    }
}
