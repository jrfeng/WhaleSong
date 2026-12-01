import SwiftUI

/// 山峦：三层平滑的山脊剪影，越靠前越实
struct RidgesSpectrumRenderer: SpectrumRenderer {
    private let layers = 3

    func draw(context: inout GraphicsContext, size: CGSize, levels: [Float], palette: [Color]) {
        let count = levels.count
        guard count > 1 else { return }

        for layer in 0..<layers {
            let gain = 1 - CGFloat(layer) * 0.18
            var points: [CGPoint] = [CGPoint(x: 0, y: size.height)]
            for index in 0..<count {
                let level = sample(levels, index: index, count: count)
                let height = max(1, level * size.height * 0.9 * gain)
                let x = CGFloat(index) * size.width / CGFloat(count - 1)
                points.append(CGPoint(x: x, y: size.height - height))
            }
            points.append(CGPoint(x: size.width, y: size.height))

            var path = Path()
            path.move(to: points[0])
            for index in 1..<(points.count - 1) {
                let mid = CGPoint(
                    x: (points[index].x + points[index + 1].x) / 2,
                    y: (points[index].y + points[index + 1].y) / 2
                )
                path.addQuadCurve(to: mid, control: points[index])
            }
            path.addLine(to: points[points.count - 1])
            path.closeSubpath()

            let tint = color(palette, index: layer, count: layers)
            context.fill(path, with: .color(tint.opacity(0.20 + 0.16 * Double(layers - layer))))
        }
    }
}
