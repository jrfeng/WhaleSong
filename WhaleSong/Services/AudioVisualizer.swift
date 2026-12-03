import AVFoundation
import Foundation

/// 一次播放界面会话的频谱采集器。
///
/// 打开播放界面时创建并 `attach`，关闭时 `detach` 后直接丢弃；
/// 不复用实例，避免处理二次挂载。音频 tap 的实时回调在这里，
/// FFT 与电平计算仍由 `SpectrumAnalyzer` 完成。
final class AudioVisualizer: @unchecked Sendable {
    let analyzer = SpectrumAnalyzer()

    private weak var item: AVPlayerItem?
    private var tap: MTAudioProcessingTap?
    private var didAttach = false
    private var didDetach = false

    /// 把 tap 挂到当前播放条目上；只允许成功调用一次。
    @discardableResult
    func attach(to item: AVPlayerItem) -> Bool {
        guard !didAttach, !didDetach, tap == nil else { return false }
        guard let asset = item.asset as? AVURLAsset,
              let track = asset.tracks(withMediaType: .audio).first else { return false }
        didAttach = true

        let clientInfo = Unmanaged.passRetained(self)
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: clientInfo.toOpaque(),
            init: visualizerTapInit,
            finalize: visualizerTapFinalize,
            prepare: visualizerTapPrepare,
            unprepare: visualizerTapUnprepare,
            process: visualizerTapProcess
        )
        var tapRef: MTAudioProcessingTap?
        let status = MTAudioProcessingTapCreate(
            kCFAllocatorDefault,
            &callbacks,
            kMTAudioProcessingTapCreationFlag_PostEffects,
            &tapRef
        )
        guard status == noErr, let tap = tapRef else {
            clientInfo.release()
            return false
        }

        let params = AVMutableAudioMixInputParameters(track: track)
        params.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [params]
        item.audioMix = mix

        self.item = item
        self.tap = tap
        analyzer.start()
        return true
    }

    /// 摘掉 tap 并停止分析；调用后此实例不再复用。
    func detach() {
        guard !didDetach else { return }
        didDetach = true
        item?.audioMix = nil
        item = nil
        tap = nil
        analyzer.stop()
    }

    deinit {
        item?.audioMix = nil
        analyzer.stop()
    }
}

// MARK: - Tap 回调

private let visualizerTapInit: MTAudioProcessingTapInitCallback = { _, clientInfo, storageOut in
    storageOut.pointee = clientInfo
}

private let visualizerTapFinalize: MTAudioProcessingTapFinalizeCallback = { tap in
    Unmanaged<AudioVisualizer>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
}

private let visualizerTapPrepare: MTAudioProcessingTapPrepareCallback = { tap, _, format in
    let visualizer = Unmanaged<AudioVisualizer>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
    let asbd = format.pointee
    if asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0 {
        visualizer.analyzer.configure(sampleRate: asbd.mSampleRate)
    }
}

private let visualizerTapUnprepare: MTAudioProcessingTapUnprepareCallback = { _ in }

private let visualizerTapProcess: MTAudioProcessingTapProcessCallback = { tap, numberFrames, _, bufferList, framesOut, flagsOut in
    var timeRange = CMTimeRange()
    let status = MTAudioProcessingTapGetSourceAudio(tap, numberFrames, bufferList, flagsOut, &timeRange, framesOut)
    guard status == noErr else { return }

    let visualizer = Unmanaged<AudioVisualizer>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
    let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
    guard let buffer = buffers.first, let raw = buffer.mData else { return }
    let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
    guard count > 0 else { return }
    visualizer.analyzer.ingestRealtime(raw.assumingMemoryBound(to: Float.self), count: count)
}
