import Foundation

/// 频谱数值的展示模型：以 30fps 拉取分析器数据，并做快起慢落的平滑
@MainActor
@Observable
final class SpectrumLevelsModel {
    private(set) var levels: [Float] = []

    private var analyzer: SpectrumAnalyzer?
    private var task: Task<Void, Never>?

    func attach(_ analyzer: SpectrumAnalyzer) {
        self.analyzer = analyzer
        if levels.count != analyzer.bandCount {
            levels = [Float](repeating: 0, count: analyzer.bandCount)
        }
        guard task == nil else { return }
        task = Task { @MainActor [weak self] in
            var lastTick = DispatchTime.now().uptimeNanoseconds
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: 33_000_000)
                } catch {
                    // sleep 被取消：直接结束任务，避免取消后又跑一轮。
                    return
                }
                guard !Task.isCancelled else { return }
                // 视图被释放或 detach 后直接退出，不要用 continue 空转成孤儿任务。
                guard let self, let analyzer = self.analyzer else { return }

                let now = DispatchTime.now().uptimeNanoseconds
                let elapsed = min(max(Double(now - lastTick) / 1_000_000_000, 0.001), 0.1)
                lastTick = now

                let target = analyzer.currentLevels()
                if self.levels.count != target.count {
                    self.levels = target
                    continue
                }
                // 原系数按 33ms 一帧调校；按实际间隔补偿，避免调度漂移改变速度。
                let attack = 1 - pow(0.45, elapsed / 0.033)
                let release = pow(0.88, elapsed / 0.033)
                var next = self.levels
                for index in next.indices {
                    let value = target[index]
                    next[index] = value > next[index]
                        ? next[index] + (value - next[index]) * Float(attack)
                        : next[index] * Float(release)
                }
                self.levels = next
            }
        }
    }

    func detach() {
        task?.cancel()
        task = nil
        analyzer = nil
    }
}
