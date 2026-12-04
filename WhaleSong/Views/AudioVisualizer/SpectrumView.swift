import SwiftUI

/// 播放界面的频谱视图：数据来自 SpectrumAnalyzer，按样式选择对应的渲染器
struct SpectrumView: View {
    let analyzer: SpectrumAnalyzer
    let palette: [Color]
    var style: SpectrumStyle = .mirrored
    var isActive: Bool = true

    @State private var model = SpectrumLevelsModel()

    private var renderer: (any SpectrumRenderer)? {
        switch style {
        case .mirrored: MirroredSpectrumRenderer()
        case .blocks: BlocksSpectrumRenderer()
        case .bars: BarsSpectrumRenderer()
        case .dots: DotsSpectrumRenderer()
        case .ribbon: RibbonSpectrumRenderer()
        case .ridges: RidgesSpectrumRenderer()
        // 环形频谱画在封面周围，由 RadialSpectrumView 负责
        case .radial: nil
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isActive)) { timeline in
            Canvas { context, size in
                guard let renderer else { return }
                let levels = model.levels(target: analyzer.currentLevels(), at: timeline.date)
                renderer.draw(context: &context, size: size, levels: levels, palette: palette)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 40)
        .onChange(of: ObjectIdentifier(analyzer)) { _, _ in model.reset() }
    }
}

#Preview("频谱样式") {
    VStack(spacing: 12) {
        ForEach(SpectrumStyle.allCases) { style in
            SpectrumView(analyzer: SpectrumAnalyzer(), palette: ArtworkPalette.fallback, style: style)
        }
    }
    .padding()
    .frame(width: 520)
}
