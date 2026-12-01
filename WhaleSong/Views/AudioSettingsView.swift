import SwiftUI

/// 设置 → 音频：输出设备、系统音量、打断处理、系统媒体中心
struct AudioSettingsView: View {
    @Environment(AudioSessionController.self) private var session
    @Environment(NowPlayingController.self) private var nowPlaying
    @Environment(PlayerController.self) private var player

    var body: some View {
        Form {
            outputSection
            interruptionSection
            mediaSection
        }
        .formStyle(.grouped)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var outputSection: some View {
        Section {
            LabeledContent("输出设备", value: deviceNameText)
            LabeledContent("采样率", value: sampleRateText)
            LabeledContent("声道", value: channelText)
            systemVolumeRow
            Button("刷新设备信息") { session.refresh() }
        } header: {
            Text("输出设备")
        } footer: {
            Text("设备切换（如拔掉耳机、连接蓝牙）会自动更新这里的信息。")
        }
    }

    private var systemVolumeRow: some View {
        HStack {
            Text("系统音量")
            if let volume = session.systemVolume {
                Slider(
                    value: Binding(get: { volume }, set: { _ = session.setSystemVolume($0) }),
                    in: 0...1
                )
                Text(volume, format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 42, alignment: .trailing)
            } else {
                Spacer()
                Text("该设备不支持音量控制")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var interruptionSection: some View {
        Section {
            Toggle("其他 App 播放音频时自动暂停", isOn: Binding(
                get: { session.autoPauseOnInterruption },
                set: { session.autoPauseOnInterruption = $0 }
            ))
            Toggle("对方停止后自动继续播放", isOn: Binding(
                get: { session.autoResumeAfterInterruption },
                set: { session.autoResumeAfterInterruption = $0 }
            ))
            LabeledContent("其他 App 正在输出音频", value: session.otherAudioActive ? String(localized: "是") : String(localized: "否"))
            LabeledContent("打断次数", value: "\(session.interruptionCount)")
            LabeledContent("输出设备切换", value: String(localized: "\(session.routeChangeCount) 次"))
        } header: {
            Text("打断处理")
        } footer: {
            Text("AVAudioSession 只在 iOS 可用，这里用 Core Audio 监听本机输出设备与其他进程的音频活动，实现同等的中断暂停/恢复行为。")
        }
    }

    private var mediaSection: some View {
        Section {
            Toggle("发布「正在播放」到系统媒体中心", isOn: Binding(
                get: { nowPlaying.isEnabled },
                set: { nowPlaying.setEnabled($0) }
            ))
            LabeledContent("已发布曲目", value: nowPlaying.publishedTitle ?? String(localized: "未发布"))
            LabeledContent("播放状态", value: player.isPlaying ? String(localized: "播放中") : String(localized: "已暂停"))
        } header: {
            Text("系统媒体中心")
        } footer: {
            Text("开启后控制中心与菜单栏会显示当前曲目，键盘媒体键（播放/暂停、上一首、下一首、快进快退 10 秒）由本 App 接管。")
        }
    }

    private var deviceNameText: String {
        guard let name = session.output?.name, !name.isEmpty else { return String(localized: "未知") }
        return name
    }

    private var sampleRateText: String {
        guard let rate = session.output?.sampleRate, rate > 0 else { return "—" }
        return String(format: "%.1f kHz", rate / 1000)
    }

    private var channelText: String {
        guard let channels = session.output?.channels, channels > 0 else { return "—" }
        return channels == 2 ? String(localized: "立体声（2）") : "\(channels)"
    }
}

#Preview("音频设置") {
    AudioSettingsView()
        .previewEnvironment()
        .frame(width: 520, height: 480)
}
