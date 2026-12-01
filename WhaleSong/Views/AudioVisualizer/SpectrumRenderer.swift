import SwiftUI

/// 一种频谱样式的绘制器：只负责按给定的频段电平画图
protocol SpectrumRenderer {
    func draw(context: inout GraphicsContext, size: CGSize, levels: [Float], palette: [Color])
}

extension SpectrumRenderer {
    /// 第 index 个采样点在 levels 中对应的值
    func sample(_ levels: [Float], index: Int, count: Int) -> CGFloat {
        guard !levels.isEmpty, count > 0 else { return 0 }
        let position = Double(index) * Double(levels.count) / Double(count)
        return CGFloat(levels[min(levels.count - 1, Int(position))])
    }

    /// 按横向位置取调色板颜色
    func color(_ palette: [Color], index: Int, count: Int) -> Color {
        guard !palette.isEmpty else { return .accentColor }
        return palette[min(palette.count - 1, index * palette.count / max(1, count))]
    }
}
