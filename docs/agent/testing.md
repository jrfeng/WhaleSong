# 测试

## 1. 运行

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild -project WhaleSong.xcodeproj -scheme WhaleSong \
  -configuration Debug -derivedDataPath build/DiagDerived test
```

当前 **132 个用例，全绿**。测试宿主是 App 本体，跑完可能残留进程：

```bash
pkill -9 -f "DerivedData.*WhaleSong.app/Contents/MacOS" 2>/dev/null
```

## 2. 文件地图

| 文件 | 用例数 | 覆盖 |
|---|---|---|
| `PlayerControllerTests.swift` | 11 | 队列构建、随机、循环、会话恢复（不恢复播放进度） |
| `LibraryImporterTests.swift` | 16 | WAV 导入、按路径去重、重扫、丢失标记、元数据、封面配色提取 |
| `LibraryActionsTests.swift` | 16 | 歌单增删改、曲目删除清理引用、筛选/排序 |
| `NowPlayingTests.swift` | 9 | 正在播放元数据字典、发布/暂停、命令判定 |
| `SpectrumAnalyzerTests.swift` | 5 | 频率峰值定位、静音全零、归一化、低频段至少一个 bin、样式 round-trip |
| `PlaylistTransferTests.swift` | 5 | 歌单 JSON 导出结构、按路径/文件名匹配、重名后缀、非法格式 |
| `PlaylistTests.swift` | 2 | 追加去重、移除、排序 |
| `CloudFileMonitorTests.swift` | 8 | 本地/云端/下载中/已下载状态分类、缓存读取、iCloud 文件夹判定、立即返回、缺失文件按本地处理 |
| `AppLanguageTests.swift` | 6 | 语言映射、持久化、`AppleLanguages` 写入/清理 |
| `TestSupport.swift` | 0 | 生成合法 PCM WAV、临时目录 |

## 3. 写测试的约定

- `@MainActor final class XxxTests: XCTestCase`
- SwiftData 用内存容器：
  ```swift
  let config = ModelConfiguration(isStoredInMemoryOnly: true, allowsSave: true)
  let container = try! ModelContainer(for: Schema([Track.self, Playlist.self, LibraryFolder.self]), configurations: [config])
  ```
- 需要真实音频文件时用 `TestSupport.writeWAV(to:seconds:sampleRate:channels:)`，写到临时目录并在结束时清理
- 不依赖网络、iCloud、系统音频设备；`CloudFileMonitor` 只测本地文件路径分支
- 断言信息写中文，失败时能直接定位

## 4. 什么时候必须加测试

- 纯逻辑（队列/循环/随机、导入去重、歌单操作、JSON 编解码、FFT 分频）
- 修 bug 时：先写能复现的断言，再修
- 纯视觉/窗口行为（动画、chrome 隐藏）不写 UI 测试，靠手动验证并在汇报里说明
