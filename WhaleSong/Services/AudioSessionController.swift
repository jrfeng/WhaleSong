import AppKit
import CoreAudio
import Foundation
import SwiftData

/// macOS 上的「音频会话」：AVAudioSession 只在 iOS 可用（`API_UNAVAILABLE(macos)`），
/// 这里用 Core Audio 的 HAL 属性监听实现同等职责——
/// 输出设备路由变化、系统输出音量、以及「其他 App 正在输出音频」的打断检测。
@MainActor
@Observable
final class AudioSessionController {
    /// 当前默认输出设备
    struct OutputDevice: Equatable {
        var id: AudioObjectID
        var name: String
        var sampleRate: Double
        var channels: Int
    }

    private(set) var output: OutputDevice?
    private(set) var systemVolume: Double?
    private(set) var otherAudioActive = false
    private(set) var routeChangeCount = 0
    private(set) var lastRouteChangeAt: Date?
    private(set) var lastInterruptionAt: Date?
    private(set) var interruptionCount = 0

    /// 其他 App 开始输出音频时暂停自己的播放
    var autoPauseOnInterruption: Bool {
        didSet { defaults.set(autoPauseOnInterruption, forKey: Self.autoPauseKey) }
    }

    /// 其他 App 停止输出后自动恢复播放
    var autoResumeAfterInterruption: Bool {
        didSet { defaults.set(autoResumeAfterInterruption, forKey: Self.autoResumeKey) }
    }

    private static let autoPauseKey = "audioSession.autoPause"
    private static let autoResumeKey = "audioSession.autoResume"

    private let player: PlayerController
    private let defaults: UserDefaults

    private struct Listener {
        let id: UUID
        var objectID: AudioObjectID
        var address: AudioObjectPropertyAddress
        var block: AudioObjectPropertyListenerBlock
    }

    private var listeners: [Listener] = []
    private var deviceListenersInstalled = false
    private var pollTimer: Timer?
    private var wasOtherAudioActive = false
    private var wasPlayingBeforeInterruption = false
    private var isRefreshing = false
    private var needsRefresh = false
    /// 所有 Core Audio HAL 调用都排到这条串行队列，避免阻塞主线程
    private let halQueue = DispatchQueue(label: "WhaleSong.hal", qos: .utility)

    init(player: PlayerController, defaults: UserDefaults = .standard) {
        self.player = player
        self.defaults = defaults
        autoPauseOnInterruption = defaults.object(forKey: Self.autoPauseKey) as? Bool ?? true
        autoResumeAfterInterruption = defaults.object(forKey: Self.autoResumeKey) as? Bool ?? true
        refresh()
        installDefaultDeviceListener()
        startPolling()
    }

    // MARK: - 刷新

    private struct Snapshot {
        var device: OutputDevice?
        var volume: Double?
        var otherAudioActive: Bool
    }

    /// 重新读取输出设备、系统音量与其他 App 的音频活动。
    /// Core Audio 查询可能被 coreaudiod 卡住，绝不能放在主线程同步执行。
    func refresh() {
        if isRefreshing {
            needsRefresh = true
            return
        }
        isRefreshing = true
        let candidates = Set(
            NSWorkspace.shared.runningApplications
                .filter { $0.activationPolicy == .regular }
                .map(\.processIdentifier)
        )
        let queue = halQueue
        queue.async {
            let snapshot = Self.readSnapshot(candidatePIDs: candidates)
            Task { @MainActor [weak self] in
                self?.apply(snapshot)
            }
        }
    }

    private func apply(_ snapshot: Snapshot) {
        let oldDeviceID = output?.id
        let deviceChanged = oldDeviceID != snapshot.device?.id

        if deviceChanged {
            removeDeviceListeners(for: oldDeviceID)
            deviceListenersInstalled = false
        }

        output = snapshot.device
        systemVolume = snapshot.volume
        otherAudioActive = snapshot.otherAudioActive

        if snapshot.device != nil && !deviceListenersInstalled {
            installDeviceListeners()
            deviceListenersInstalled = true
        }

        evaluateInterruption()

        isRefreshing = false
        if needsRefresh {
            needsRefresh = false
            refresh()
        }
    }

    nonisolated private static func readSnapshot(candidatePIDs: Set<pid_t>) -> Snapshot {
        let device = currentOutputDevice()
        return Snapshot(
            device: device,
            volume: device.flatMap { systemVolume(of: $0.id) },
            otherAudioActive: isOtherAudioActive(excludingPID: getpid(), candidatePIDs: candidatePIDs)
        )
    }

    /// 设置系统输出音量（设备支持时）。HAL 写入放后台，滑块先乐观更新。
    func setSystemVolume(_ value: Double) {
        guard let device = output else { return }
        let clamped = min(max(value, 0), 1)
        systemVolume = clamped
        let queue = halQueue
        queue.async {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            var volume = Float32(clamped)
            let size = UInt32(MemoryLayout<Float32>.size)
            _ = AudioObjectSetPropertyData(device.id, &address, 0, nil, size, &volume)
        }
    }

    // MARK: - 设备与音量查询

    nonisolated static func currentOutputDevice() -> OutputDevice? {
        let deviceID = defaultOutputDeviceID()
        guard deviceID != AudioObjectID(kAudioObjectUnknown), deviceID != 0 else { return nil }
        return OutputDevice(
            id: deviceID,
            name: deviceName(deviceID),
            sampleRate: nominalSampleRate(deviceID),
            channels: outputChannelCount(deviceID)
        )
    }

    nonisolated static func defaultOutputDeviceID() -> AudioObjectID {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID
        )
        guard status == noErr else { return AudioObjectID(kAudioObjectUnknown) }
        return AudioObjectID(deviceID)
    }

    nonisolated static func deviceName(_ deviceID: AudioObjectID) -> String {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var name: CFString = "" as CFString
        var size = UInt32(MemoryLayout<CFString>.size)
        let status = withUnsafeMutablePointer(to: &name) { pointer -> OSStatus in
            AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, UnsafeMutableRawPointer(pointer))
        }
        guard status == noErr else { return "" }
        return name as String
    }

    nonisolated static func nominalSampleRate(_ deviceID: AudioObjectID) -> Double {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var rate: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &rate)
        guard status == noErr else { return 0 }
        return rate
    }

    nonisolated static func outputChannelCount(_ deviceID: AudioObjectID) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &size) == noErr, size > 0 else {
            return 0
        }
        let raw = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, raw) == noErr else { return 0 }
        let buffers = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return buffers.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    nonisolated static func systemVolume(of deviceID: AudioObjectID) -> Double? {
        for element in [kAudioObjectPropertyElementMain, 1, 2] {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: element
            )
            var volume: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &volume) == noErr {
                return Double(volume)
            }
        }
        return nil
    }

    /// 是否有其他进程正在向输出设备送音频（排除本进程与系统守护进程）
    nonisolated static func isOtherAudioActive(excludingPID pid: pid_t) -> Bool {
        let candidates = Set(
            NSWorkspace.shared.runningApplications
                .filter { $0.activationPolicy == .regular }
                .map(\.processIdentifier)
        )
        return isOtherAudioActive(excludingPID: pid, candidatePIDs: candidates)
    }

    nonisolated static func isOtherAudioActive(excludingPID pid: pid_t, candidatePIDs: Set<pid_t>) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        let systemObject = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(systemObject, &address, 0, nil, &size) == noErr, size > 0 else {
            return false
        }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var processes = [AudioObjectID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(systemObject, &address, 0, nil, &size, &processes) == noErr else {
            return false
        }

        for process in processes {
            var pidAddress = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyPID,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var processPID: pid_t = 0
            var pidSize = UInt32(MemoryLayout<pid_t>.size)
            guard AudioObjectGetPropertyData(process, &pidAddress, 0, nil, &pidSize, &processPID) == noErr else {
                continue
            }
            if processPID == pid { continue }
            // 候选 PID 已在主线程从 NSWorkspace 过滤好，后台只做 HAL 查询
            guard candidatePIDs.contains(processPID) else {
                continue
            }

            var runAddress = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyIsRunningOutput,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var running: UInt32 = 0
            var runSize = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(process, &runAddress, 0, nil, &runSize, &running) == noErr, running != 0 {
                return true
            }
        }
        return false
    }

    // MARK: - 打断判定（可测试）

    static func shouldInterrupt(isPlaying: Bool, otherAudioActive: Bool, autoPause: Bool) -> Bool {
        isPlaying && otherAudioActive && autoPause
    }

    static func shouldResume(
        wasPlayingBeforeInterruption: Bool,
        otherAudioActive: Bool,
        autoResume: Bool,
        isPlaying: Bool
    ) -> Bool {
        wasPlayingBeforeInterruption && !otherAudioActive && autoResume && !isPlaying
    }

    // MARK: - 监听

    private func installDefaultDeviceListener() {
        addListener(
            objectID: AudioObjectID(kAudioObjectSystemObject),
            selector: kAudioHardwarePropertyDefaultOutputDevice,
            scope: kAudioObjectPropertyScopeGlobal
        )
    }

    private func installDeviceListeners() {
        guard let device = output else { return }
        addListener(objectID: device.id, selector: kAudioDevicePropertyNominalSampleRate, scope: kAudioObjectPropertyScopeOutput)
        addListener(objectID: device.id, selector: kAudioDevicePropertyVolumeScalar, scope: kAudioObjectPropertyScopeOutput, element: kAudioObjectPropertyElementMain)
        addListener(objectID: device.id, selector: kAudioDevicePropertyDeviceIsRunningSomewhere, scope: kAudioObjectPropertyScopeOutput)
    }

    private func removeDeviceListeners(for deviceID: AudioObjectID? = nil) {
        let device = deviceID ?? output?.id
        let doomed = listeners.filter { listener in
            guard let device else { return false }
            return listener.objectID == device
        }
        listeners.removeAll { listener in
            guard let device else { return false }
            return listener.objectID == device
        }
        let queue = halQueue
        queue.async {
            for listener in doomed {
                var address = listener.address
                AudioObjectRemovePropertyListenerBlock(listener.objectID, &address, queue, listener.block)
            }
        }
    }

    private func addListener(
        objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
    ) {
        let address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
        let id = UUID()
        let queue = halQueue
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in self?.handlePropertyChange() }
        }
        listeners.append(Listener(id: id, objectID: objectID, address: address, block: block))

        queue.async {
            var address = address
            let status = AudioObjectAddPropertyListenerBlock(objectID, &address, queue, block)
            if status != noErr {
                Task { @MainActor [weak self] in
                    self?.listeners.removeAll { $0.id == id }
                }
            }
        }
    }

    private func handlePropertyChange() {
        let previousDeviceID = output?.id
        refresh()
        if let device = output, device.id != previousDeviceID {
            routeChangeCount += 1
            lastRouteChangeAt = .now
        }
    }

    private func startPolling() {
        let timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func poll() {
        refresh()
    }

    private func evaluateInterruption() {
        let active = otherAudioActive
        guard active != wasOtherAudioActive else { return }
        wasOtherAudioActive = active
        if active {
            lastInterruptionAt = .now
            interruptionCount += 1
            if Self.shouldInterrupt(isPlaying: player.isPlaying, otherAudioActive: true, autoPause: autoPauseOnInterruption) {
                wasPlayingBeforeInterruption = true
                player.togglePlay()
            }
        } else {
            if Self.shouldResume(
                wasPlayingBeforeInterruption: wasPlayingBeforeInterruption,
                otherAudioActive: false,
                autoResume: autoResumeAfterInterruption,
                isPlaying: player.isPlaying
            ) {
                player.togglePlay()
            }
            wasPlayingBeforeInterruption = false
        }
    }
}
