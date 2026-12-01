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
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 33_000_000)
                guard let self, let analyzer = self.analyzer else { continue }
                let target = analyzer.currentLevels()
                if self.levels.count != target.count {
                    self.levels = target
                    continue
                }
                var next = self.levels
                for index in next.indices {
                    let value = target[index]
                    next[index] = value > next[index]
                        ? next[index] + (value - next[index]) * 0.55
                        : next[index] * 0.88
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
