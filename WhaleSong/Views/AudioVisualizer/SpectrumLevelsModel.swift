import Foundation

/// 频谱显示的插值器：由 TimelineView 按屏幕刷新率驱动。
/// FFT 仍由 SpectrumAnalyzer 在后台以 30fps 产出目标值，这里只负责把显示值平滑地追过去。
@MainActor
final class SpectrumLevelsModel {
    private var levels: [Float] = []
    private var lastDate: Date?

    /// 返回当前帧应绘制的 levels。
    /// 首次调用直接采用目标值；之后按真实时间差补偿插值速度。
    func levels(target: [Float], at date: Date) -> [Float] {
        if levels.count != target.count {
            levels = target
            lastDate = date
            return levels
        }

        guard let lastDate else {
            self.lastDate = date
            return levels
        }

        let elapsed = min(max(date.timeIntervalSince(lastDate), 1.0 / 240.0), 0.1)
        self.lastDate = date

        // 原系数按 33ms 一帧调校；按真实 delta 补偿，避免刷新率/调度漂移改变速度。
        let attack = Float(1 - pow(0.45, elapsed / 0.033))
        let release = Float(pow(0.88, elapsed / 0.033))
        for index in levels.indices {
            let value = target[index]
            levels[index] = value > levels[index]
                ? levels[index] + (value - levels[index]) * attack
                : levels[index] * release
        }
        return levels
    }

    func reset() {
        levels = []
        lastDate = nil
    }
}
