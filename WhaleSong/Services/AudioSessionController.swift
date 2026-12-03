import AppKit
import CoreAudio
import Foundation
import IOBluetooth
import SwiftData

/// macOS 上的「音频会话」：AVAudioSession 只在 iOS 可用（`API_UNAVAILABLE(macos)`），
/// 这里用 Core Audio 的 HAL 属性监听实现同等职责——
/// 输出设备路由变化、以及「其他 App 正在输出音频」的打断检测。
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
    private static let pauseOnHeadphoneKey = "audioSession.pauseOnHeadphoneDisconnect"

    /// 断开耳机/蓝牙耳机时暂停播放；关闭后不再检测
    var pauseOnHeadphoneDisconnect: Bool {
        didSet {
            defaults.set(pauseOnHeadphoneDisconnect, forKey: Self.pauseOnHeadphoneKey)
            previousPrivateOutput = false
            refresh()
        }
    }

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
    private var previousPrivateOutput = false
    private var dataSourceListenerInstalled = false
    /// 所有 Core Audio HAL 调用都排到这条串行队列，避免阻塞主线程
    private let halQueue = DispatchQueue(label: "WhaleSong.hal", qos: .utility)

    init(player: PlayerController, defaults: UserDefaults = .standard) {
        self.player = player
        self.defaults = defaults
        autoPauseOnInterruption = defaults.object(forKey: Self.autoPauseKey) as? Bool ?? true
        autoResumeAfterInterruption = defaults.object(forKey: Self.autoResumeKey) as? Bool ?? true
        pauseOnHeadphoneDisconnect = defaults.object(forKey: Self.pauseOnHeadphoneKey) as? Bool ?? true
        refresh()
        installDefaultDeviceListener()
        startPolling()
    }

    // MARK: - 刷新

    private struct Snapshot {
        var device: OutputDevice?
        var otherAudioActive: Bool
        var deviceIDs: Set<AudioObjectID>
        var isBuiltInOutput: Bool
        var isPrivateOutput: Bool
    }

    /// 重新读取输出设备与其他 App 的音频活动。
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
        let detectHeadphones = pauseOnHeadphoneDisconnect
        let queue = halQueue
        queue.async { [weak self] in
            let snapshot = Self.readSnapshot(candidatePIDs: candidates, detectHeadphones: detectHeadphones)
            Task { @MainActor in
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
            dataSourceListenerInstalled = false
        }

        if !pauseOnHeadphoneDisconnect && dataSourceListenerInstalled {
            removeDataSourceListener()
        }

        output = snapshot.device
        otherAudioActive = snapshot.otherAudioActive

        if snapshot.device != nil && !deviceListenersInstalled {
            installDeviceListeners()
            deviceListenersInstalled = true
        }
        if pauseOnHeadphoneDisconnect && snapshot.isBuiltInOutput && !dataSourceListenerInstalled {
            addDataSourceListener()
        }

        if pauseOnHeadphoneDisconnect,
           player.isPlaying,
           previousPrivateOutput,
           !snapshot.isPrivateOutput {
            let oldStillExists = oldDeviceID.map { snapshot.deviceIDs.contains($0) } ?? false
            let sameDevice = oldDeviceID != nil && oldDeviceID == snapshot.device?.id
            if Self.shouldPauseOnHeadphoneLoss(
                wasPrivate: previousPrivateOutput,
                isPrivate: snapshot.isPrivateOutput,
                oldDeviceStillExists: oldStillExists,
                sameDevice: sameDevice
            ) {
                player.pause()
            }
        }
        previousPrivateOutput = snapshot.isPrivateOutput

        evaluateInterruption()

        isRefreshing = false
        if needsRefresh {
            needsRefresh = false
            refresh()
        }
    }

    nonisolated private static func readSnapshot(candidatePIDs: Set<pid_t>, detectHeadphones: Bool) -> Snapshot {
        let device = currentOutputDevice()
        let ids = allDeviceIDs()
        let builtIn = device.map { transportType(of: $0.id) == kAudioDeviceTransportTypeBuiltIn } ?? false
        return Snapshot(
            device: device,
            otherAudioActive: isOtherAudioActive(excludingPID: getpid(), candidatePIDs: candidatePIDs),
            deviceIDs: ids,
            isBuiltInOutput: builtIn,
            isPrivateOutput: detectHeadphones ? isPrivateHeadphone(device) : false
        )
    }

    // MARK: - 设备查询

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

    // MARK: - 耳机/设备类型

    nonisolated static func allDeviceIDs() -> Set<AudioObjectID> {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let systemObject = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(systemObject, &address, 0, nil, &size) == noErr, size > 0 else {
            return []
        }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var ids = [AudioObjectID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(systemObject, &address, 0, nil, &size, &ids) == noErr else {
            return []
        }
        return Set(ids)
    }

    nonisolated static func transportType(of deviceID: AudioObjectID) -> UInt32 {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &value) == noErr else { return 0 }
        return value
    }

    nonisolated static func dataSource(of deviceID: AudioObjectID) -> UInt32? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDataSource,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    nonisolated static func fourCC(_ value: String) -> UInt32 {
        value.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
    }

    /// 当前输出是否为“私密设备”：内置耳机孔，或蓝牙耳机/耳麦
    nonisolated static func isPrivateHeadphone(_ device: OutputDevice?) -> Bool {
        guard let device else { return false }
        let transport = transportType(of: device.id)
        if transport == kAudioDeviceTransportTypeBuiltIn {
            return dataSource(of: device.id) == fourCC("hdpn")
        }
        if transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE {
            return isBluetoothHeadphone(device.id)
        }
        return false
    }

    nonisolated static func deviceUID(of deviceID: AudioObjectID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: CFString = "" as CFString
        var size = UInt32(MemoryLayout<CFString>.size)
        let status = withUnsafeMutablePointer(to: &value) { pointer -> OSStatus in
            AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, UnsafeMutableRawPointer(pointer))
        }
        guard status == noErr else { return nil }
        return value as String
    }

    nonisolated static func bluetoothMAC(fromUID uid: String) -> String? {
        let head = uid.split(separator: ":").first.map(String.init) ?? uid
        let hex = head
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: ":", with: "")
            .uppercased()
        guard hex.count == 12, hex.allSatisfy(\.isHexDigit) else { return nil }
        var pairs: [String] = []
        var index = hex.startIndex
        for _ in 0..<6 {
            let next = hex.index(index, offsetBy: 2)
            pairs.append(String(hex[index..<next]))
            index = next
        }
        return pairs.joined(separator: "-")
    }

    nonisolated static func isBluetoothHeadphone(_ deviceID: AudioObjectID) -> Bool {
        guard let uid = deviceUID(of: deviceID),
              let mac = bluetoothMAC(fromUID: uid) else { return false }
        let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        let device = paired.first { $0.addressString?.caseInsensitiveCompare(mac) == .orderedSame }
            ?? IOBluetoothDevice(addressString: mac)
        guard let device, device.deviceClassMajor == UInt32(kBluetoothDeviceClassMajorAudio) else { return false }
        switch device.deviceClassMinor {
        case UInt32(kBluetoothDeviceClassMinorAudioHeadset),
             UInt32(kBluetoothDeviceClassMinorAudioHandsFree),
             UInt32(kBluetoothDeviceClassMinorAudioHeadphones):
            return true
        default:
            return false
        }
    }

    nonisolated static func shouldPauseOnHeadphoneLoss(
        wasPrivate: Bool,
        isPrivate: Bool,
        oldDeviceStillExists: Bool,
        sameDevice: Bool
    ) -> Bool {
        wasPrivate && !isPrivate && (sameDevice || !oldDeviceStillExists)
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
        addListener(objectID: device.id, selector: kAudioDevicePropertyDeviceIsRunningSomewhere, scope: kAudioObjectPropertyScopeOutput)
    }

    private func addDataSourceListener() {
        guard let device = output else { return }
        dataSourceListenerInstalled = true
        addListener(
            objectID: device.id,
            selector: kAudioDevicePropertyDataSource,
            scope: kAudioObjectPropertyScopeOutput
        )
    }

    private func removeDataSourceListener() {
        let doomed = listeners.filter { $0.address.mSelector == kAudioDevicePropertyDataSource }
        listeners.removeAll { $0.address.mSelector == kAudioDevicePropertyDataSource }
        dataSourceListenerInstalled = false
        let queue = halQueue
        queue.async {
            for listener in doomed {
                var address = listener.address
                AudioObjectRemovePropertyListenerBlock(listener.objectID, &address, queue, listener.block)
            }
        }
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

        queue.async { [weak self] in
            var address = address
            let status = AudioObjectAddPropertyListenerBlock(objectID, &address, queue, block)
            if status != noErr {
                Task { @MainActor in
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
