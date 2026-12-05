import AVFoundation
import Foundation

/// 每个播放条目一个频谱采集器。
///
/// tap 在 item 创建时挂好，避免播放中改 `audioMix` 造成卡顿；
/// 播放界面关闭时只停用分析，不摘 tap。切歌或清空队列时 detach 并丢弃。
/// FFT 与电平计算仍由 `SpectrumAnalyzer` 完成。
final class AudioSpectrumTap: @unchecked Sendable {
    let analyzer = SpectrumAnalyzer()

    private weak var item: AVPlayerItem?
    private var tap: MTAudioProcessingTap?
    private var didAttach = false
    private var didDetach = false
    /// 由播放界面可见性控制：关闭时保留 tap（避免改 audioMix 造成卡顿），但不再拷贝 PCM。
    private var isActive = false
    private let realtimeLock = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)

    init() {
        realtimeLock.initialize(to: os_unfair_lock())
    }

    deinit {
        item?.audioMix = nil
        analyzer.stop()
        realtimeLock.deinitialize(count: 1)
        realtimeLock.deallocate()
    }

    /// 把 tap 挂到当前播放条目上；只允许成功调用一次。
    /// 音轨信息改用 async load，避免 macOS 13 起废弃的同步 tracks API。
    @discardableResult
    @MainActor
    func attach(to item: AVPlayerItem, asset: AVURLAsset? = nil) -> Bool {
        guard !didAttach, !didDetach, tap == nil else { return false }
        guard let asset = asset ?? item.asset as? AVURLAsset else { return false }
        didAttach = true

        Task { @MainActor [weak self, weak item] in
            guard let self, !self.didDetach, let item else { return }
            guard let tracks = try? await asset.loadTracks(withMediaType: .audio),
                  let track = tracks.first else { return }
            self.install(track: track, on: item)
        }
        return true
    }

    @MainActor
    private func install(track: AVAssetTrack, on item: AVPlayerItem) {
        guard !didDetach, tap == nil else { return }

        let clientInfo = Unmanaged.passRetained(self)
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: clientInfo.toOpaque(),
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
        guard status == noErr, let tap = tapRef else {
            clientInfo.release()
            return
        }

        let params = AVMutableAudioMixInputParameters(track: track)
        params.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [params]
        item.audioMix = mix

        self.item = item
        self.tap = tap
    }

    func isAttached(to item: AVPlayerItem) -> Bool {
        self.item === item
    }

    /// 播放界面打开/关闭时切换分析，不修改 item.audioMix，避免音频管线重配。
    func setActive(_ active: Bool) {
        os_unfair_lock_lock(realtimeLock)
        isActive = active
        os_unfair_lock_unlock(realtimeLock)
        if active {
            analyzer.start()
        } else {
            analyzer.stop()
        }
    }

    /// 实时回调进来后先看播放界面是否可见；不可见就完全不拷贝 PCM。
    func ingestRealtime(_ samples: UnsafePointer<Float>, count: Int) {
        guard count > 0, os_unfair_lock_trylock(realtimeLock) else { return }
        let active = isActive
        os_unfair_lock_unlock(realtimeLock)
        guard active else { return }
        analyzer.ingestRealtime(samples, count: count)
    }

    /// 摘掉 tap 并停止分析；调用后此实例不再复用。
    func detach() {
        guard !didDetach else { return }
        didDetach = true
        setActive(false)
        item?.audioMix = nil
        item = nil
        tap = nil
    }

}

// MARK: - Tap 回调

private let spectrumTapInit: MTAudioProcessingTapInitCallback = { _, clientInfo, storageOut in
    storageOut.pointee = clientInfo
}

private let spectrumTapFinalize: MTAudioProcessingTapFinalizeCallback = { tap in
    Unmanaged<AudioSpectrumTap>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
}

private let spectrumTapPrepare: MTAudioProcessingTapPrepareCallback = { tap, _, format in
    let spectrumTap = Unmanaged<AudioSpectrumTap>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
    let asbd = format.pointee
    if asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0 {
        spectrumTap.analyzer.configure(sampleRate: asbd.mSampleRate)
    }
}

private let spectrumTapUnprepare: MTAudioProcessingTapUnprepareCallback = { _ in }

private let spectrumTapProcess: MTAudioProcessingTapProcessCallback = { tap, numberFrames, _, bufferList, framesOut, flagsOut in
    var timeRange = CMTimeRange()
    let status = MTAudioProcessingTapGetSourceAudio(tap, numberFrames, bufferList, flagsOut, &timeRange, framesOut)
    guard status == noErr else { return }

    let spectrumTap = Unmanaged<AudioSpectrumTap>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
    let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
    guard let buffer = buffers.first, let raw = buffer.mData else { return }
    let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
    guard count > 0 else { return }
    spectrumTap.ingestRealtime(raw.assumingMemoryBound(to: Float.self), count: count)
}
