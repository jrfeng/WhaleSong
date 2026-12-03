# 三端适配实验（本地分支）

> 分支：`experiment/ios-ipados-macos`
> 状态：MVP，仅本地实验，不推送 GitHub。

## 目标

在保留现有 macOS 功能的前提下，让同一套工程可以构建：

- macOS 14+
- iOS 17+
- iPadOS 17+

当前阶段只验证 iOS/iPadOS 的**导入与播放最小闭环**，不追求功能对齐。

## 工程方式

仍然只有 `WhaleSong` 一个 App target，通过 SDK 条件排除文件：

- macOS 构建：排除 `WhaleSong/Mobile/` 下的文件
- iOS/iPadOS 构建：排除 AppKit、Core Audio HAL、macOS 专用视图与服务

关键 build settings（由 `Tools/generate_project.py` 生成）：

```text
SDKROOT = auto
SUPPORTED_PLATFORMS = macosx iphoneos iphonesimulator
TARGETED_DEVICE_FAMILY = 1,2
IPHONEOS_DEPLOYMENT_TARGET = 17.0
EXCLUDED_SOURCE_FILE_NAMES[sdk=iphoneos*] = ...
EXCLUDED_SOURCE_FILE_NAMES[sdk=iphonesimulator*] = ...
EXCLUDED_SOURCE_FILE_NAMES[sdk=macosx*] = ...
```

## 共享代码

- `Models/`：`Track` / `Playlist` / `LibraryFolder`
- `PlayerController`
- `CloudFileMonitor`
- `AudioSpectrumTap` / `SpectrumAnalyzer`（暂未接入移动 UI）
- `LibraryActions`
- `PlaylistTransfer`
- `StoreLocation`
- `MetadataTextRepair`
- `Formatting`

## 移动端新增

`WhaleSong/Mobile/`

| 文件 | 职责 |
|---|---|
| `MobileApp.swift` | iOS/iPadOS App 入口、ModelContainer、AVAudioSession |
| `MobileRootView.swift` | 曲目列表、文件导入、删除、迷你播放条 |
| `MobileLibraryImporter.swift` | 从 Files 选择音频并复制到 App Documents/Imports |
| `MobileMetadataReader.swift` | AVFoundation 元数据、封面缩略图、采样率/声道 |
| `MobileTrackRow.swift` | 移动端曲目行 |
| `MobileArtworkImage.swift` | UIImage 封面 |
| `MobilePlayerBar.swift` | 底部迷你播放条 |
| `MobileNowPlayingView.swift` | 全屏播放页、进度、播放控制 |

## 构建

macOS：

```bash
./build.sh
```

iOS 模拟器：

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
xcodebuild -project WhaleSong.xcodeproj -scheme WhaleSong \
  -configuration Debug -derivedDataPath build/iOSDerived \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' build
```

安装到模拟器：

```bash
xcrun simctl install 'iPhone 18 Pro' \
  build/iOSDerived/Build/Products/Debug-iphonesimulator/WhaleSong.app
xcrun simctl launch 'iPhone 18 Pro' local.whalesong
```

## 当前限制

- iOS 只能通过 Files 选择**单个/多个音频文件**；不支持选择文件夹、网络卷、iCloud 文件夹监听
- 导入时复制到 `Documents/Imports`，不是原地引用
- 无歌单、收藏、搜索、排序、设置、频谱、队列管理
- 无锁屏/控制中心 Now Playing 与远程控制
- 无 iCloud 同步
- 无 iOS App Icon 资源（模拟器可运行，正式发布前需补）
- 未处理 iOS 文件 provider 失效、后台导入、磁盘空间
- 未做 iPhone/iPad 分栏与横屏专项适配
- 真机需要签名团队；当前只验证模拟器

## 建议后续

1. iPad `NavigationSplitView` + 侧栏歌单/文件夹
2. `AVAudioSession` 打断、路由变化、锁屏 Now Playing
3. iOS App Icon / Launch Screen 资源
4. Files 文件夹授权（security-scoped bookmark）与 iCloud
5. 歌单/收藏/搜索/排序
6. iOS 单元测试 target
7. App Store 许可与签名方案
