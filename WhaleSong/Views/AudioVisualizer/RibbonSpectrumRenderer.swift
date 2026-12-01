import SwiftUI

/// 声波丝带：上下对称的渐变带，加白色描边
struct RibbonSpectrumRenderer: SpectrumRenderer {
    func draw(context: inout GraphicsContext, size: CGSize, levels: [Float], palette: [Color]) {
        let count = levels.count
        guard count > 1 else { return }
        let step = size.width / CGFloat(count - 1)
        let middle = size.height / 2
        var upper: [CGPoint] = []
        var lower: [CGPoint] = []

        for index in 0..<count {
            let level = sample(levels, index: index, count: count)
            let offset = max(2, level * size.height * 0.44)
            let x = CGFloat(index) * step
            upper.append(CGPoint(x: x, y: middle - offset))
            lower.append(CGPoint(x: x, y: middle + offset))
        }

        var path = Path()
        path.move(to: upper[0])
        for point in upper.dropFirst() { path.addLine(to: point) }
        for point in lower.reversed() { path.addLine(to: point) }
        path.closeSubpath()

        context.fill(
            path,
            with: .linearGradient(
                Gradient(colors: [
                    color(palette, index: count - 1, count: count).opacity(0.85),
                    color(palette, index: count / 2, count: count).opacity(0.85),
                    color(palette, index: 0, count: count).opacity(0.85)
                ]),
                startPoint: .zero,
                endPoint: CGPoint(x: size.width, y: 0)
            )
        )

        var topLine = Path()
        topLine.move(to: upper[0])
        for point in upper.dropFirst() { topLine.addLine(to: point) }
        var bottomLine = Path()
        bottomLine.move(to: lower[0])
        for point in lower.dropFirst() { bottomLine.addLine(to: point) }
        let highlight = Color.white.opacity(0.55)
        context.stroke(topLine, with: .color(highlight), lineWidth: 1.5)
        context.stroke(bottomLine, with: .color(highlight.opacity(0.8)), lineWidth: 1.5)
    }
}
