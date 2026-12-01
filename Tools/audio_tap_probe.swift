// 独立小工具：验证 MTAudioProcessingTap 能否从 AVPlayer 拿到 PCM，并用 FFT 画 8 段方块条
// 用法: xcrun swift Tools/audio_tap_probe.swift <音频文件> [秒数]
import AVFoundation
import Accelerate
import Foundation

final class SpectrumAnalyzer {
    private let lock = NSLock()
    private let fftSize = 1024
    private let log2n: vDSP_Length
    private let setup: FFTSetup
    private let window: [Float]
    private var split: DSPSplitComplex

    private(set) var callbacks = 0
    private(set) var frames = 0
    private(set) var peak: Float = 0
    private var levels = [Float](repeating: 0, count: 8)
    private var bandRanges: [(Int, Int)] = []
    private var format: AudioStreamBasicDescription?

    init() {
        log2n = vDSP_Length(log2(Float(fftSize)))
        setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        var w = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&w, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))
        window = w
        let half = fftSize / 2
        split = DSPSplitComplex(
            realp: UnsafeMutablePointer<Float>.allocate(capacity: half),
            imagp: UnsafeMutablePointer<Float>.allocate(capacity: half)
        )
    }

    func configure(_ format: AudioStreamBasicDescription) {
        self.format = format
        let sr = format.mSampleRate > 0 ? format.mSampleRate : 44100
        let binHz = sr / Double(fftSize)
        let low = 40.0, high = min(16000.0, sr / 2)
        bandRanges = (0..<8).map { i in
            let f0 = low * pow(high / low, Double(i) / 8)
            let f1 = low * pow(high / low, Double(i + 1) / 8)
            return (max(1, Int(f0 / binHz)), max(1, Int(f1 / binHz)))
        }
    }

    func process(bufferList: UnsafeMutablePointer<AudioBufferList>, frameCount: Int) {
        guard let format else { return }
        let abl = UnsafeMutableAudioBufferListPointer(bufferList)
        guard let buffer = abl.first, let raw = buffer.mData else { return }
        let isFloat = format.mFormatFlags & kAudioFormatFlagIsFloat != 0
        let isNonInterleaved = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
        _ = isNonInterleaved

        var samples = [Float]()
        if isFloat {
            let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
            let ptr = raw.assumingMemoryBound(to: Float.self)
            samples = Array(UnsafeBufferPointer(start: ptr, count: count))
        } else {
            // 非 float 格式时做一次转换（16 位小端）
            let count = Int(buffer.mDataByteSize) / MemoryLayout<Int16>.size
            let ptr = raw.assumingMemoryBound(to: Int16.self)
            samples = (0..<count).map { Float(ptr[$0]) / 32768.0 }
        }
        guard !samples.isEmpty else { return }

        var localCallbacks = 0
        var localFrames = 0
        var localPeak: Float = 0
        var newLevels = [Float](repeating: 0, count: 8)

        if samples.count >= fftSize {
            let offset = max(0, (samples.count - fftSize) / 2)
            var frame = Array(samples[offset..<(offset + fftSize)])
            vDSP_vmul(frame, 1, window, 1, &frame, 1, vDSP_Length(fftSize))

            frame.withUnsafeBufferPointer { buf in
                buf.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: fftSize / 2) { complex in
                    vDSP_ctoz(complex, 2, &split, 1, vDSP_Length(fftSize / 2))
                }
            }
            vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))

            var magnitudes = [Float](repeating: 0, count: fftSize / 2)
            vDSP_zvabs(&split, 1, &magnitudes, 1, vDSP_Length(fftSize / 2))

            for (index, range) in bandRanges.enumerated() {
                let lo = min(range.0, magnitudes.count - 1)
                let hi = min(range.1, magnitudes.count)
                guard hi > lo else { continue }
                var sum: Float = 0
                for bin in lo..<hi { sum += magnitudes[bin] }
                let average = sum / Float(hi - lo)
                newLevels[index] = sqrt(average)
            }
        }

        if let peakLevel = newLevels.max(), peakLevel > 0 {
            newLevels = newLevels.map { pow(min(1, $0 / peakLevel), 0.6) }
        }

        localCallbacks += 1
        localFrames += frameCount
        localPeak = max(localPeak, samples.map(abs).max() ?? 0)

        lock.lock()
        callbacks += localCallbacks
        frames += localFrames
        peak = max(peak, localPeak)
        for i in 0..<8 {
            levels[i] = max(newLevels[i], levels[i] * 0.82)
        }
        lock.unlock()
    }

    func snapshot() -> ([Float], Int, Int, Float) {
        lock.lock()
        defer { lock.unlock() }
        return (levels, callbacks, frames, peak)
    }
}

let tapInit: MTAudioProcessingTapInitCallback = { _, clientInfo, storageOut in
    storageOut.pointee = clientInfo
}
let tapFinalize: MTAudioProcessingTapFinalizeCallback = { tap in
    Unmanaged<SpectrumAnalyzer>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
}
let tapPrepare: MTAudioProcessingTapPrepareCallback = { tap, _, format in
    let analyzer = Unmanaged<SpectrumAnalyzer>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
    let asbd = format.pointee
    print("prepare: sr=\(asbd.mSampleRate) ch=\(asbd.mChannelsPerFrame) bits=\(asbd.mBitsPerChannel) float=\((asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0)")
    analyzer.configure(asbd)
}
let tapUnprepare: MTAudioProcessingTapUnprepareCallback = { _ in }
let tapProcess: MTAudioProcessingTapProcessCallback = { tap, numberFrames, _, bufferList, framesOut, flagsOut in
    var timeRange = CMTimeRange()
    let status = MTAudioProcessingTapGetSourceAudio(tap, numberFrames, bufferList, flagsOut, &timeRange, framesOut)
    guard status == noErr else { return }
    let analyzer = Unmanaged<SpectrumAnalyzer>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
    analyzer.process(bufferList: bufferList, frameCount: Int(framesOut.pointee))
}

guard CommandLine.arguments.count > 1 else {
    print("用法: xcrun swift Tools/audio_tap_probe.swift <音频文件> [秒数]")
    exit(1)
}
let url = URL(fileURLWithPath: CommandLine.arguments[1])
let duration = Double(CommandLine.arguments.dropFirst(2).first ?? "8") ?? 8
let asset = AVURLAsset(url: url)
guard let audioTrack = asset.tracks(withMediaType: .audio).first else {
    print("没有音频轨道: \(url.path)")
    exit(1)
}
let analyzer = SpectrumAnalyzer()
var callbacks = MTAudioProcessingTapCallbacks(
    version: kMTAudioProcessingTapCallbacksVersion_0,
    clientInfo: Unmanaged.passRetained(analyzer).toOpaque(),
    init: tapInit,
    finalize: tapFinalize,
    prepare: tapPrepare,
    unprepare: tapUnprepare,
    process: tapProcess
)
var tapRef: MTAudioProcessingTap?
let createStatus = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tapRef)
guard createStatus == noErr, let tap = tapRef else {
    print("MTAudioProcessingTapCreate 失败: \(createStatus)")
    exit(1)
}
let params = AVMutableAudioMixInputParameters(track: audioTrack)
params.audioTapProcessor = tap
let mix = AVMutableAudioMix()
mix.inputParameters = [params]
let item = AVPlayerItem(asset: asset)
item.audioMix = mix
let player = AVPlayer(playerItem: item)
player.volume = 0.2
player.play()
print("开始播放: \(url.lastPathComponent)，采样 \(duration) 秒")

let timer = Timer(timeInterval: 0.08, repeats: true) { _ in
    let (levels, callbacks, _, peak) = analyzer.snapshot()
    var line = ""
    for level in levels {
        let blocks = min(8, Int((level * 8).rounded()))
        line += String(repeating: "█", count: blocks).padding(toLength: 8, withPad: "·", startingAt: 0)
        line += " "
    }
    print("\r\(line) cb=\(callbacks)", terminator: "")
}
RunLoop.main.add(timer, forMode: .common)

DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
    timer.invalidate()
    player.pause()
    let (_, callbacks, frames, peak) = analyzer.snapshot()
    print("\n---")
    print("callbacks=\(callbacks) frames=\(frames) peak=\(String(format: "%.3f", peak))")
    print(callbacks > 0 ? "RESULT: TAP OK" : "RESULT: TAP DID NOT FIRE")
    exit(0)
}
RunLoop.main.run()
