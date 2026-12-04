import Accelerate
import Foundation
import os

/// 纯 FFT 分析器：接收 PCM、输出频段能量。
/// 音频 tap 的挂载由 `AudioSpectrumTap` 负责，这里不直接接触 AVPlayer。
final class SpectrumAnalyzer: @unchecked Sendable {
    static let defaultBandCount = 24

    let bandCount: Int
    private let fftSize: Int
    private let log2n: vDSP_Length
    private let fftSetup: FFTSetup
    private let window: [Float]
    private let split: DSPSplitComplex

    private let lock = NSLock()
    private var levels: [Float]
    private let analysisQueue = DispatchQueue(label: "WhaleSong.spectrum", qos: .userInitiated)
    private var analysisScratch: [Float]

    /// 实时线程与后台分析线程之间只交换一块预分配缓冲：
    /// tap 回调里不做分配、不取 NSLock、不 dispatch，避免卡住音频渲染线程。
    private let realtimeLock: UnsafeMutablePointer<os_unfair_lock>
    private let realtimeBuffer: UnsafeMutablePointer<Float>
    private let realtimeCapacity = 16384
    private var realtimeCount = 0
    private var timer: DispatchSourceTimer?

    private var sampleRate: Double = 44100
    private var bandRanges: [(Int, Int)] = []
    private var frequencyRange: SpectrumFrequencyRange

    init(
        bandCount: Int = SpectrumAnalyzer.defaultBandCount,
        fftSize: Int = 2048,
        frequencyRange: SpectrumFrequencyRange? = nil
    ) {
        self.bandCount = bandCount
        self.fftSize = fftSize
        self.frequencyRange = frequencyRange ?? .current
        log2n = vDSP_Length(log2(Float(fftSize)))
        fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        var window = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))
        self.window = window
        let half = fftSize / 2
        split = DSPSplitComplex(
            realp: UnsafeMutablePointer<Float>.allocate(capacity: half),
            imagp: UnsafeMutablePointer<Float>.allocate(capacity: half)
        )
        levels = [Float](repeating: 0, count: bandCount)
        analysisScratch = [Float](repeating: 0, count: fftSize)
        realtimeLock = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        realtimeLock.initialize(to: os_unfair_lock())
        realtimeBuffer = UnsafeMutablePointer<Float>.allocate(capacity: realtimeCapacity)
        updateBandRanges()
    }

    deinit {
        timer?.cancel()
        realtimeBuffer.deallocate()
        realtimeLock.deinitialize(count: 1)
        realtimeLock.deallocate()
        split.realp.deallocate()
        split.imagp.deallocate()
    }

    // MARK: - 生命周期

    /// 开始消费实时缓冲；由 AudioSpectrumTap 在挂上 tap 后调用。
    func start() {
        startTimer()
    }

    /// 停止消费并清空电平；detach 后不再复用这个分析器。
    func stop() {
        timer?.cancel()
        timer = nil
        os_unfair_lock_lock(realtimeLock)
        realtimeCount = 0
        os_unfair_lock_unlock(realtimeLock)
        lock.lock()
        levels = [Float](repeating: 0, count: bandCount)
        lock.unlock()
    }

    // MARK: - 分析（内部供测试调用）

    func configure(sampleRate: Double) {
        self.sampleRate = sampleRate > 0 ? sampleRate : 44100
        refreshFrequencyRangeIfNeeded()
        updateBandRanges()
    }

    /// 实时线程调用：只做一次 trylock + memcpy，失败就丢掉这一帧。
    /// 不分配内存、不取 NSLock、不 dispatch，避免阻塞音频渲染。
    func ingestRealtime(_ samples: UnsafePointer<Float>, count: Int) {
        guard count > 0, os_unfair_lock_trylock(realtimeLock) else { return }
        let copied = min(count, realtimeCapacity, fftSize)
        realtimeBuffer.update(from: samples, count: copied)
        realtimeCount = copied
        os_unfair_lock_unlock(realtimeLock)
    }

    private func startTimer() {
        timer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: analysisQueue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(33), leeway: .milliseconds(5))
        timer.setEventHandler { [weak self] in
            self?.consumePending()
        }
        timer.resume()
        self.timer = timer
    }

    /// 后台串行队列：把实时缓冲搬到分析缓冲，再做 FFT。
    private func consumePending() {
        var count = 0
        os_unfair_lock_lock(realtimeLock)
        count = min(realtimeCount, fftSize)
        if count > 0 {
            analysisScratch.withUnsafeMutableBufferPointer { destination in
                guard let base = destination.baseAddress else { return }
                base.update(from: realtimeBuffer, count: count)
            }
        }
        realtimeCount = 0
        os_unfair_lock_unlock(realtimeLock)

        guard count > 0 else { return }
        let bands = computeBands(samples: analysisScratch, count: count)

        lock.lock()
        for index in levels.indices {
            let target = bands[index]
            // 快起慢落，避免方块抖动
            levels[index] = target > levels[index]
                ? levels[index] + (target - levels[index]) * 0.65
                : levels[index] * 0.82
        }
        lock.unlock()
    }

    /// 同步分析一段采样（供单元测试使用）
    func analyze(samples: [Float]) {
        lock.lock()
        levels = computeBands(samples: samples, count: samples.count)
        lock.unlock()
    }

    private func computeBands(samples: [Float], count: Int) -> [Float] {
        refreshFrequencyRangeIfNeeded()
        var bands = [Float](repeating: 0, count: bandCount)
        guard count > 0 else { return bands }
        var frame = Array(samples.prefix(fftSize))
        if frame.count < fftSize { frame += [Float](repeating: 0, count: fftSize - frame.count) }
        vDSP_vmul(frame, 1, window, 1, &frame, 1, vDSP_Length(fftSize))
        frame.withUnsafeBufferPointer { buffer in
            buffer.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: fftSize / 2) { complex in
                let splitInput = split
                withUnsafePointer(to: splitInput) { pointer in
                    vDSP_ctoz(complex, 2, pointer, 1, vDSP_Length(fftSize / 2))
                }
            }
        }
        var working = split
        withUnsafeMutablePointer(to: &working) { pointer in
            vDSP_fft_zrip(fftSetup, pointer, 1, log2n, FFTDirection(FFT_FORWARD))
        }

        var magnitudes = [Float](repeating: 0, count: fftSize / 2)
        withUnsafePointer(to: working) { pointer in
            vDSP_zvabs(pointer, 1, &magnitudes, 1, vDSP_Length(fftSize / 2))
        }

        // 按绝对幅度映射到 dB，而不是每帧除以最强频段。
        // 后者会让低频始终接近 1，高频只剩很小的相对值，听感上就是右侧不动。
        let magnitudeScale = Float(fftSize) / 2
        let floorDB: Float = -70
        let rangeDB = -floorDB
        for (index, range) in bandRanges.enumerated() {
            let low = min(range.0, magnitudes.count - 1)
            let high = min(range.1, magnitudes.count)
            guard high > low else { continue }
            var power: Float = 0
            for bin in low..<high {
                let amplitude = magnitudes[bin] / magnitudeScale
                power += amplitude * amplitude
            }
            let rms = sqrt(power / Float(high - low))
            let db = 20 * log10(max(rms, 1e-7))
            bands[index] = max(0, min(1, (db - floorDB) / rangeDB))
        }
        return bands
    }

    func currentLevels() -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        return levels
    }

    // MARK: - 辅助

    private func refreshFrequencyRangeIfNeeded() {
        let current = SpectrumFrequencyRange.current
        guard current != frequencyRange else { return }
        frequencyRange = current
        updateBandRanges()
    }

    private func updateBandRanges() {
        let binHz = sampleRate / Double(fftSize)
        let low = frequencyRange.low
        let high = min(frequencyRange.high, sampleRate / 2)
        guard high > low else { bandRanges = []; return }

        // 低频段在 1024 点 FFT 下可能不足一个 bin，逐段保证至少占 1 个 bin，
        // 否则前几列会永远是 0。
        var edges = (0...bandCount).map { index -> Int in
            let frequency = low * pow(high / low, Double(index) / Double(bandCount))
            return max(1, Int((frequency / binHz).rounded()))
        }
        for index in 1...bandCount where edges[index] <= edges[index - 1] {
            edges[index] = edges[index - 1] + 1
        }
        bandRanges = (0..<bandCount).map { (edges[$0], edges[$0 + 1]) }
    }
}

