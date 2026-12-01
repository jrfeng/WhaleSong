import Foundation

/// 播放界面底部频谱的样式
enum SpectrumStyle: String, CaseIterable, Identifiable {
    case mirrored
    case blocks
    case bars
    case dots
    case ribbon
    case ridges
    case radial

    static let defaultsKey = "player.spectrumStyle"
    static let defaultStyle: SpectrumStyle = .mirrored

    var id: String { rawValue }

    var label: String {
        switch self {
        case .mirrored: String(localized: "镜像")
        case .blocks: String(localized: "方块")
        case .bars: String(localized: "柱状")
        case .dots: String(localized: "圆点")
        case .ribbon: String(localized: "声波丝带")
        case .ridges: String(localized: "山峦")
        case .radial: String(localized: "环形频谱")
        }
    }

    var symbol: String {
        switch self {
        case .mirrored: "arrow.left.and.right"
        case .blocks: "square.grid.3x3"
        case .bars: "chart.bar.fill"
        case .dots: "circle.grid.3x3"
        case .ribbon: "waveform.path"
        case .ridges: "mountain.2.fill"
        case .radial: "circle.dotted"
        }
    }
}
