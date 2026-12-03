import AVFoundation
import Accelerate
import Foundation
import os

/// 从 AVPlayer 的音频管线（MTAudioProcessingTap）取 PCM，做 FFT 得到频段能量，
/// 供「播放」窗口画方块频谱。实时线程只做拷贝，FFT 在后台串行队列完成。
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
    private var tap: MTAudioProcessingTap?

    init(bandCount: Int = SpectrumAnalyzer.defaultBandCount, fftSize: Int = 2048) {
        self.bandCount = bandCount
        self.fftSize = fftSize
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

    // MARK: - 取 PCM

    /// 给 AVPlayerItem 挂上音频 tap（post-effects）
    func attach(to item: AVPlayerItem, asset: AVURLAsset) {
        guard let track = asset.tracks(withMediaType: .audio).first else { return }
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: Unmanaged.passRetained(self).toOpaque(),
            init: spectrumTapInit,
            finalize: spectrumTapFinalize,
            prepare: spectrumTapPrepare,
            unprepare: spectrumTapUnprepare,
            process: spectrumTapProcess
        )
        var tapRef: MTAudioProcessingTap?
        let status = MTAudioProcessingTapCreate(
            kCFAllocatorDefault,
            &callbacks,
            kMTAudioProcessingTapCreationFlag_PostEffects,
            &tapRef
        )
        guard status == noErr, let tap = tapRef else { return }
        self.tap = tap

        let params = AVMutableAudioMixInputParameters(track: track)
        params.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [params]
        item.audioMix = mix
        startTimer()
    }

    func detach() {
        timer?.cancel()
        timer = nil
        tap = nil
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
        var bands = [Float](repeating: 0, count: bandCount)
        guard count > 0 else { return bands }
        var frame = Array(samples.prefix(fftSize))
        if frame.count < fftSize { frame += [Float](repeating: 0, count: fftSize - frame.count) }
        vDSP_vmul(frame, 1, window, 1, &frame, 1, vDSP_Length(fftSize))
        frame.withUnsafeBufferPointer { buffer in
            buffer.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: fftSize / 2) { complex in
                var splitInput = split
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

        for (index, range) in bandRanges.enumerated() {
            let low = min(range.0, magnitudes.count - 1)
            let high = min(range.1, magnitudes.count)
            guard high > low else { continue }
            var sum: Float = 0
            for bin in low..<high { sum += magnitudes[bin] }
            bands[index] = sqrt(sum / Float(high - low))
        }
        if let peak = bands.max(), peak > 0 {
            bands = bands.map { pow(min(1, $0 / peak), 0.6) }
        }
        return bands
    }

    func currentLevels() -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        return levels
    }

    // MARK: - 辅助

    private func updateBandRanges() {
        let binHz = sampleRate / Double(fftSize)
        let low = 40.0
        let high = min(16000.0, sampleRate / 2)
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

// MARK: - Tap 回调

private let spectrumTapInit: MTAudioProcessingTapInitCallback = { _, clientInfo, storageOut in
    storageOut.pointee = clientInfo
}

private let spectrumTapFinalize: MTAudioProcessingTapFinalizeCallback = { tap in
    Unmanaged<SpectrumAnalyzer>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
}

private let spectrumTapPrepare: MTAudioProcessingTapPrepareCallback = { tap, _, format in
    let analyzer = Unmanaged<SpectrumAnalyzer>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
    let asbd = format.pointee
    if asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0 {
        analyzer.configure(sampleRate: asbd.mSampleRate)
    }
}

private let spectrumTapUnprepare: MTAudioProcessingTapUnprepareCallback = { _ in }

private let spectrumTapProcess: MTAudioProcessingTapProcessCallback = { tap, numberFrames, _, bufferList, framesOut, flagsOut in
    var timeRange = CMTimeRange()
    let status = MTAudioProcessingTapGetSourceAudio(tap, numberFrames, bufferList, flagsOut, &timeRange, framesOut)
    guard status == noErr else { return }
    let analyzer = Unmanaged<SpectrumAnalyzer>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
    let abl = UnsafeMutableAudioBufferListPointer(bufferList)
    guard let buffer = abl.first, let raw = buffer.mData else { return }
    let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
    guard count > 0 else { return }
    let pointer = raw.assumingMemoryBound(to: Float.self)
    analyzer.ingestRealtime(pointer, count: count)
}
