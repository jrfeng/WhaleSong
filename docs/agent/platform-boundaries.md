# 平台边界

> 当前不做 iOS / iPadOS target，但共享代码要保持可移植。
> 目标不是提前抽象一切，而是守住“哪些代码可以直接复用、哪些必须重写”的边界。

## 1. 共享核心

以下文件应保持跨平台，不引入 AppKit、Core Audio HAL、IOBluetooth、NSWorkspace 等 macOS 专属能力：

| 文件 | 职责 |
|---|---|
| `WhaleSong/Models/Track.swift` | 曲目模型 |
| `WhaleSong/Models/Playlist.swift` | 歌单模型 |
| `WhaleSong/Models/LibraryFolder.swift` | 文件夹模型 |
| `WhaleSong/Models/Enums.swift` | 排序、筛选等枚举 |
| `WhaleSong/Services/PlayerController.swift` | 播放、队列、进度 |
| `WhaleSong/Services/CloudFileMonitor.swift` | iCloud 文件状态 |
| `WhaleSong/Services/AudioSpectrumTap.swift` | 音频 tap 生命周期 |
| `WhaleSong/Services/SpectrumAnalyzer.swift` | FFT 与频段能量 |
| `WhaleSong/Services/LibraryActions.swift` | 资料库增删与歌单引用 |
| `WhaleSong/Services/PlaylistTransfer.swift` | 歌单 JSON |
| `WhaleSong/Utilities/StoreLocation.swift` | SwiftData 存储位置 |
| `WhaleSong/Utilities/MetadataTextRepair.swift` | 元数据字符串修复 |
| `WhaleSong/Utilities/Formatting.swift` | 时长、采样率等格式化 |

检查：

```bash
python3 Tools/check_platform_boundaries.py
```

新增共享核心文件时，把它加入脚本的 `SHARED_CORE` 列表。

## 2. macOS 专属

以下能力目前只对 macOS 提供，移动端需要单独实现或降级：

| 能力 | 文件 | 移动端替代 |
|---|---|---|
| App 入口 / 场景 / 命令 | `WhaleSongApp.swift`、`AppDelegate.swift` | SwiftUI iOS App 入口 |
| 主窗口 / 侧栏 / 播放界面 / 设置 | `Views/` | 独立的移动端 UI |
| 文件选择、目录扫描、导入 | `LibraryImporter.swift` | Files document picker + security-scoped bookmark |
| 元数据 / 封面 | `AudioMetadataReader.swift`、`FileIconArtwork.swift`、`ArtworkProcessor` | AVFoundation + UIImage / ImageIO |
| 音频设备 / 音量 / 打断 | `AudioSessionController.swift` | `AVAudioSession` |
| 系统“正在播放” | `NowPlayingController.swift` | `MPNowPlayingInfoCenter` + 远程命令（可复用 MediaPlayer 部分） |
| 网络卷 | `VolumeLocator.swift` | 基本不适用，改用 Files / iCloud |
| 窗口与文件打开 | `WindowOpener.swift`、`OpenFileCoordinator.swift` | iOS scene / `.fileImporter` |
| 语言切换 | `AppLanguage.swift` | iOS 跟随系统，通常不需要 |
| 封面主色 | `ArtworkPalette.swift` | CoreGraphics / UIImage 版本 |

## 3. 未来需要分叉的接口

真正开始 iOS 时再引入协议，不要现在写只有 macOS 实现的空壳：

- `FileLibraryProviding`：macOS 路径/网络卷 vs iOS security-scoped bookmark
- `AudioSessionProviding`：Core Audio HAL vs `AVAudioSession`
- `NowPlayingProviding`：AppKit 细节 vs iOS 锁屏/控制中心
- `ArtworkRendering`：`NSImage` vs `UIImage` / `CGImage`

## 4. 新代码规则

1. 模型、播放、队列、歌单、元数据字符串处理优先放在共享核心。
2. 共享核心不 `import AppKit` / `CoreAudio` / `IOBluetooth`。
3. 平台专属代码集中在一个文件，不要散落在共享逻辑里。
4. 暂时只支持 macOS 的改动，交付说明里必须明确写“仅 macOS”，不要静默引入平台锁定。
5. 不为了未来移动端提前重写现有 macOS UI；共享的是状态和数据，不是整套视图。
6. 不提前为单一实现引入协议；等第二个平台真正落地时再抽象。

## 5. 当前实验分支

本地 `experiment/ios-ipados-macos` 有 iOS/iPadOS MVP（导入、播放、迷你播放条、全屏播放页），仅作为参考实现，**不合并到 dev**。

真正启动 iOS 时再从 `dev` 新建实验分支，按本文边界抽接口，而不是直接搬 macOS 视图。
