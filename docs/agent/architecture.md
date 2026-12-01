# 架构

## 1. 技术栈

| 能力 | 实现 |
|---|---|
| UI | SwiftUI（原生控件、SF Symbols、String Catalog 本地化） |
| 数据 | SwiftData（`Track` / `Playlist` / `LibraryFolder`） |
| 音频播放 | AVFoundation `AVPlayer` |
| 频谱 | `MTAudioProcessingTap` 取 PCM + Accelerate `vDSP` FFT |
| 系统媒体中心 | MediaPlayer（`MPNowPlayingInfoCenter` / `MPRemoteCommandCenter`） |
| 音频设备 / 音量 / 打断 | Core Audio HAL（macOS 无 `AVAudioSession`） |
| 元数据 / 封面 | AVFoundation + 自写 FLAC `PICTURE` 解析 + 文件自定义图标（icns） |
| 工程生成 | `Tools/generate_project.py` 手写 `project.pbxproj` |

无第三方依赖。

## 2. 分层

```
Views/            纯 UI，通过 @Environment 取控制器
  ├─ ContentView          主窗口骨架：侧栏 + 列表 + 播放条 + 播放界面 overlay
  ├─ NowPlayingView       播放界面（封面/频谱/进度/传输控制/关闭按钮）
  ├─ AudioVisualizer/    频谱视图、各样式渲染器、环形频谱、电平模型
  └─ SettingsView 等      设置窗口

Services/         业务逻辑（@MainActor @Observable）
  ├─ PlayerController     队列、播放、随机/循环、会话恢复、iCloud 下载等待
  ├─ LibraryImporter      扫描/导入/重扫/丢失标记/单文件导入
  ├─ LibraryActions       歌单与曲目的增删改
  ├─ NowPlayingController 系统「正在播放」与远程指令
  ├─ AudioSessionController Core Audio 设备/音量/打断
  ├─ SpectrumAnalyzer     tap + FFT，输出 24 段能量
  ├─ CloudFileMonitor     iCloud 云端状态与按需下载
  └─ PlaylistTransfer     歌单 JSON 导入导出

Models/           SwiftData @Model 与枚举
Utilities/        无状态工具与轻量协调器
  ├─ StoreLocation        存储路径 + 旧版本数据迁移
  ├─ ArtworkPalette       封面主色提取
  ├─ Formatting           时间/字节/采样率格式化
  ├─ PlayerBarMetrics     播放条高度环境值、ListBottomSpacer、通知名
  ├─ WindowOpener         AppDelegate 重开主窗口的回调
  ├─ OpenFileCoordinator  访达打开文件的暂存与通知
  └─ AppLanguage          语言选择（重启生效）
```

## 3. 数据流

```
文件夹 / 文件 ──> LibraryImporter ──> SwiftData(Track)
                                          │
                       @Query ─────────────┘
                         │
                    TrackListView（列表/搜索/排序）
                         │ 双击/播放全部
                         ▼
                   PlayerController（队列、播放）
                    │        │          │
          AVPlayer ─┘        │          └─> NowPlayingController（系统媒体中心）
                             │
                   SpectrumAnalyzer（tap → FFT）
                             │
                   SpectrumLevelsModel（30fps 平滑）
                             │
                   SpectrumView / RadialSpectrumView（Canvas）
```

## 4. 播放管线要点

- `PlayerController.makeItem(for:)` 创建 `AVPlayerItem` 时挂 `SpectrumAnalyzer.attach(to:asset:)`
- iCloud 云端文件：`CloudFileMonitor.state(for:)` 判断，未下载则 `ensureDownloaded` 后再创建 item
- 进度用 `addPeriodicTimeObserver`（0.25s），`isSeeking` 时跳过回写
- 队列持久化到 `UserDefaults`（`player.queue.trackIDs`），冷启动 `restoreLastSession()` 恢复但不自动播放
- 远程指令在 `NowPlayingController`：上一首/下一首启用，`skipForward/skipBackward` 显式禁用（否则控制中心显示 ±10 秒）
- 频谱 tap 回调只做拷贝，FFT 在后台串行队列；UI 侧 `SpectrumLevelsModel` 以 30fps 读取并做快起慢落

## 5. 窗口结构

- 主窗口：`WindowGroup("Whale Song", id: "main")`，单内容 `ContentView`
- 设置：`Settings` 场景，`SettingsView` 五个标签页（通用/播放/资料库/音频/关于）
- 播放界面：**不是独立窗口**，是 `ContentView` 里的 `.overlay`；打开时临时隐藏窗口工具栏/标题/副标题
- 播放条：`ContentView` 底部 `.overlay(alignment: .bottom)`，macOS 26+ 用 `glassEffect`

## 6. 持久化

| 数据 | 位置 |
|---|---|
| 资料库 | `~/Library/Application Support/WhaleSong/WhaleSong.store`（SwiftData SQLite） |
| 队列/进度/音量/循环/随机 | `UserDefaults`：`player.queue.trackIDs`、`player.currentTrackPath`、`player.lastPosition`、`player.volume`、`player.repeatMode`、`player.shuffle` |
| 系统媒体中心开关 | `nowPlaying.enabled` |
| 频谱样式 | `player.spectrumStyle` |
| 界面语言 | `app.language` + Foundation 的 `AppleLanguages`（重启生效） |
| 音频设置 | `AudioSessionController` 内的 keys（打断自动暂停/恢复等） |

旧版本（NutMusic / MusicPlayer）的资料库由 `StoreLocation.migrateLegacyStoreIfNeeded` 一次性搬入新目录。

## 7. 本地化

- 用户可见字符串：`String(localized:)`（少量 `LocalizedStringKey`）
- 翻译文件：`WhaleSong/Resources/Localizable.xcstrings`（String Catalog）
- `Info.plist` 的显示名等：`WhaleSong/Resources/InfoPlist.xcstrings`
- 语言切换：`AppLanguage` 写入 `AppleLanguages`，提示用户重启；Foundation 在启动时读取，无法热切换

## 8. 关键文件

| 文件 | 职责 |
|---|---|
| `WhaleSong/WhaleSongApp.swift` | `@main`、`ModelContainer`、依赖装配、场景/命令 |
| `WhaleSong/AppDelegate.swift` | Dock 重开、`application(_:open:)` |
| `WhaleSong/Views/ContentView.swift` | 主窗口骨架、chrome 隐藏、打开文件处理 |
| `WhaleSong/Views/NowPlayingView.swift` | 播放界面、关闭按钮、Esc、队列面板、极光 |
| `WhaleSong/Views/AudioVisualizer/` | 频谱视图与 7 种样式渲染器（每样式一个类型）、环形频谱、`SpectrumLevelsModel` |
| `WhaleSong/Services/PlayerController.swift` | 播放核心（最复杂的文件） |
| `WhaleSong/Services/LibraryImporter.swift` | 导入/重扫/去重/丢失标记 |
| `WhaleSong/Utilities/StoreLocation.swift` | 路径与迁移 |
| `Tools/generate_project.py` | 工程生成（新增文件必须重跑） |
