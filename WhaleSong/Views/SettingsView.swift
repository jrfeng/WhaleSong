import AppKit
import SwiftData
import SwiftUI

/// 设置窗口（⌘,）
struct SettingsView: View {
    @Query private var tracks: [Track]
    @Query private var playlists: [Playlist]
    @Query private var folders: [LibraryFolder]
    @Environment(PlayerController.self) private var player
    @Environment(LibraryImporter.self) private var importer
    @Environment(AudioSessionController.self) private var audioSession
    @AppStorage(SpectrumStyle.defaultsKey) private var spectrumStyle = SpectrumStyle.defaultStyle.rawValue
    @AppStorage(ArtworkPlaceholderStyle.defaultsKey) private var artworkPlaceholder = ArtworkPlaceholderStyle.defaultStyle.rawValue
    @AppStorage(AppLanguage.defaultsKey) private var languageRaw = AppLanguage.system.rawValue
    @State private var showRestartAlert = false

    var body: some View {
        TabView {
            generalTab
                .tabItem { Label("通用", systemImage: "gearshape") }
            playbackTab
                .tabItem { Label("settings.tab.playback", systemImage: "speaker.wave.2") }
            libraryTab
                .tabItem { Label("资料库", systemImage: "music.note.list") }
            AudioSettingsView()
                .tabItem { Label("音频", systemImage: "waveform") }
            aboutTab
                .tabItem { Label("关于", systemImage: "info.circle") }
        }
        .frame(width: 620, height: 560)
    }

    // MARK: - 通用

    private var generalTab: some View {
        Form {
            Section {
                Picker("语言", selection: Binding(
                    get: { AppLanguage(rawValue: languageRaw) ?? .system },
                    set: { language in
                        languageRaw = language.rawValue
                        AppLanguage.select(language)
                        showRestartAlert = true
                    }
                )) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(language.title).tag(language)
                    }
                }
                .pickerStyle(.menu)
            } footer: {
                Text("更改语言后需要重新启动 App 才能生效。")
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .alert("需要重新启动", isPresented: $showRestartAlert) {
            Button("重新启动") { AppLanguage.relaunch() }
            Button("稍后", role: .cancel) {}
        } message: {
            Text("更改语言后需要重新启动 App 才能生效。")
        }
    }

    // MARK: - 播放

    private var playbackTab: some View {
        Form {
            Section {
                Toggle("断开耳机时暂停播放", isOn: Binding(
                    get: { audioSession.pauseOnHeadphoneDisconnect },
                    set: { audioSession.pauseOnHeadphoneDisconnect = $0 }
                ))
            } header: {
                Text("耳机")
            } footer: {
                Text("仅检测 3.5mm 耳机拔出和蓝牙耳机/耳麦断开；蓝牙音箱不会触发。关闭后不再检测。")
            }

            Section {
                Toggle("随机播放", isOn: Binding(get: { player.isShuffled }, set: { player.setShuffled($0) }))
                Picker("循环模式", selection: Binding(get: { player.repeatMode }, set: { player.setRepeat($0) })) {
                    ForEach(RepeatMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                Toggle("静音", isOn: Binding(get: { player.isMuted }, set: { player.setMuted($0) }))
                volumeRow
            } header: {
                Text("播放")
            }

            Section {
                Picker("频谱样式", selection: Binding(
                    get: { SpectrumStyle(rawValue: spectrumStyle) ?? SpectrumStyle.defaultStyle },
                    set: { spectrumStyle = $0.rawValue }
                )) {
                    ForEach(SpectrumStyle.allCases) { style in
                        Label(style.label, systemImage: style.symbol).tag(style)
                    }
                }
            } header: {
                Text("播放界面")
            } footer: {
                Text("也可以在播放界面右键快速切换频谱样式。")
            }

            Section {
                Picker("无封面时", selection: Binding(
                    get: { ArtworkPlaceholderStyle(rawValue: artworkPlaceholder) ?? ArtworkPlaceholderStyle.defaultStyle },
                    set: { artworkPlaceholder = $0.rawValue }
                )) {
                    ForEach(ArtworkPlaceholderStyle.allCases) { style in
                        Text(style.label).tag(style)
                    }
                }
                LabeledContent("预览") {
                    HStack(spacing: 8) {
                        ArtworkImage(data: nil, size: 36, title: "Aurora")
                        ArtworkImage(data: nil, size: 36, title: "Whale Song")
                    }
                }
            } header: {
                Text("封面占位")
            } footer: {
                Text("没有内嵌封面的曲目会使用所选占位图；首字符模式取歌曲名的第一个字。")
            }

            Section {
                LabeledContent("队列", value: String(localized: "\(player.queue.count) 首"))
                LabeledContent("当前曲目", value: player.currentTrack?.displayTitle ?? String(localized: "无"))
                Button("清空队列", action: player.clearQueue)
                    .disabled(player.queue.isEmpty)
            } header: {
                Text("恢复上次播放")
            } footer: {
                Text("退出 App 后会记住当前队列与播放进度，下次启动自动恢复。")
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var volumeRow: some View {
        HStack(spacing: 12) {
            Text("音量")
            Slider(value: Binding(get: { player.volume }, set: { player.setVolume($0) }), in: 0...1)
            Text(player.volume, format: .percent.precision(.fractionLength(0)))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)
        }
    }

    // MARK: - 资料库

    private var libraryTab: some View {
        Form {
            Section {
                LabeledContent("曲目", value: "\(tracks.count)")
                LabeledContent("歌单", value: "\(playlists.count)")
                LabeledContent("文件夹", value: "\(folders.count)")
                LabeledContent("丢失文件", value: "\(tracks.filter { $0.isMissing }.count)")
            } header: {
                Text("统计")
            }

            Section {
                Toggle("包含隐藏文件与隐藏目录", isOn: Binding(get: { importer.includeHiddenFiles }, set: { importer.includeHiddenFiles = $0 }))
                Button("重新扫描全部文件夹") {
                    Task {
                        for folder in folders {
                            await importer.rescan(folder: folder)
                        }
                    }
                }
                .disabled(folders.isEmpty || importer.isImporting)
                Button("刷新文件丢失状态") {
                    importer.refreshMissingStatus()
                }
            } header: {
                Text("扫描")
            }

            Section {
                Button("在访达中打开资料库目录") {
                    NSWorkspace.shared.open(StoreLocation.directory)
                }
            } header: {
                Text("存储位置")
            } footer: {
                Text(StoreLocation.directory.path)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: - 关于

    private var aboutTab: some View {
        Form {
            Section {
                HStack(spacing: 16) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Whale Song")
                            .font(.title2.weight(.semibold))
                        Text("macOS 本地音乐播放器")
                            .foregroundStyle(.secondary)
                        Text("版本 \(appVersion)")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.vertical, 6)
            }

            Section {
                Text("· 双击曲目开始播放当前列表。")
                Text("· 右键曲目可以收藏、加入歌单、在访达中显示、删除。")
                Text("· 把音乐文件夹拖到窗口即可导入（递归扫描子目录）。")
                Text("· 支持 mp3 / m4a / aac / flac / alac / wav / aiff / caf / mp4 等 AVFoundation 可解码的格式。")
                Text("· 点播放条封面进入播放界面，顶部居中的关闭按钮或 Esc 退出。")
            } header: {
                Text("使用提示")
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
    }
}

#Preview("设置") {
    SettingsView()
        .previewEnvironment()
}
