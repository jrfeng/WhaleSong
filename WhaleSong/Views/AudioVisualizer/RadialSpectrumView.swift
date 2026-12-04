import SwiftUI

/// 围绕封面的环形频谱（由 SpectrumView 的 radial 样式触发）
struct RadialSpectrumView: View {
    let analyzer: SpectrumAnalyzer
    let palette: [Color]
    let side: CGFloat
    var isActive: Bool = true

    @State private var model = SpectrumLevelsModel()

    private let rayCount = 48

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isActive)) { timeline in
            Canvas { context, size in
                let levels = model.levels(target: analyzer.currentLevels(), at: timeline.date)
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let baseRadius = side * 0.54
                let extra = side * 0.14

                for index in 0..<rayCount {
                    let level = level(at: index, levels: levels)
                    let angle = (Double(index) / Double(rayCount)) * 2 * .pi - .pi / 2
                    let start = CGPoint(
                        x: center.x + cos(angle) * baseRadius,
                        y: center.y + sin(angle) * baseRadius
                    )
                    let end = CGPoint(
                        x: center.x + cos(angle) * (baseRadius + extra * level),
                        y: center.y + sin(angle) * (baseRadius + extra * level)
                    )
                    var path = Path()
                    path.move(to: start)
                    path.addLine(to: end)
                    context.stroke(
                        path,
                        with: .color(color(for: index).opacity(0.9)),
                        style: StrokeStyle(lineWidth: 2.5, lineCap: .round)
                    )
                }
            }
        }
        .frame(width: side * 2, height: side * 2)
        .allowsHitTesting(false)
        .onChange(of: ObjectIdentifier(analyzer)) { _, _ in model.reset() }
    }

    private func level(at index: Int, levels: [Float]) -> CGFloat {
        guard !levels.isEmpty else { return 0 }
        let position = Int(Double(index) / Double(rayCount) * Double(levels.count))
        return CGFloat(levels[min(levels.count - 1, position)])
    }

    private func color(for index: Int) -> Color {
        guard !palette.isEmpty else { return .accentColor }
        return palette[(index * palette.count / rayCount) % palette.count]
    }
}

#Preview("环形频谱") {
    RadialSpectrumView(analyzer: SpectrumAnalyzer(), palette: ArtworkPalette.fallback, side: 200)
        .padding(60)
        .background(Color.black)
}
