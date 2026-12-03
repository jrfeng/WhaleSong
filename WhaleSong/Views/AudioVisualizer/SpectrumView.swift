import SwiftUI

/// 播放界面的频谱视图：数据来自 SpectrumAnalyzer，按样式选择对应的渲染器
struct SpectrumView: View {
    let analyzer: SpectrumAnalyzer
    let palette: [Color]
    var style: SpectrumStyle = .mirrored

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

    private var levels: [Float] {
        model.levels.isEmpty
            ? [Float](repeating: 0, count: analyzer.bandCount)
            : model.levels
    }

    var body: some View {
        Canvas { context, size in
            guard let renderer else { return }
            renderer.draw(context: &context, size: size, levels: levels, palette: palette)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 40)
        .onAppear { model.attach(analyzer) }
        .onChange(of: ObjectIdentifier(analyzer)) { _, _ in model.attach(analyzer) }
        .onDisappear { model.detach() }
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
