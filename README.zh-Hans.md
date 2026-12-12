# Whale Song · 鲸歌

[English](README.md) | 简体中文

![version](https://img.shields.io/badge/version-0.4.15-blue)
![required](https://img.shields.io/badge/required-macOS14+-blue)
![license](https://img.shields.io/badge/license-GPL--3.0-blue)

一个 macOS 本地音乐播放器。导入你的音乐文件夹，它负责整理、播放，并接管系统媒体键与「正在播放」。所有数据都在本机，不联网、不上传。

界面支持 English、简体中文、繁體中文、日本語、Deutsch、Français、Español、한국어。

<p align="center">
  <img src="assets/screenshots/main-window.jpg" width="880" alt="Whale Song 主窗口">
</p>

## 播放器截图

播放界面支持 7 种频谱样式，可在播放界面右键或「设置」里切换。

<p align="center">
  <img src="assets/screenshots/spectrum-mirrored.jpg" width="880" alt="Whale Song 主窗口">
</p>

**频谱样式设置:**

<p align="center">
  <img src="assets/screenshots/settings-spectrum.jpg" width="500" alt="频谱样式设置">
</p>

## 下载安装

从 **[Releases](https://github.com/jrfeng/WhaleSong/releases/latest)** 下载最新的 `WhaleSong-x.y.zip`，解压后把 `WhaleSong.app` 拖进「应用程序」。

App 是本地 ad-hoc 签名、未做公证，首次打开可能被 Gatekeeper 拦下——在访达里 **右键 App →「打开」** 即可，或者执行：

```bash
xattr -dr com.apple.quarantine /Applications/WhaleSong.app
```

需要 macOS 14 或更新版本。

## 功能

**资料库**

- 拖拽文件夹到窗口，或使用工具栏「导入音乐文件夹」；如果文件夹里有子文件夹，会先问你要不要一起导入，并可勾选「合并文件夹」决定是并进当前文件夹还是逐个建文件夹
- 递归扫描子目录，按文件路径去重；重新扫描、标记丢失文件，删记录不删文件
- 自动读取标题、艺术家、专辑、流派、作曲、年份、音轨号、时长、采样率、声道、码率、专辑封面
- 支持 iCloud Drive：云端文件有角标，播放前自动下载，下载完成后角标变成绿色对勾；位于 iCloud 的音乐文件夹会在侧栏显示云盘图标
- 侧边栏：全部曲目 / 收藏 / 专辑 / 艺术家 / 最近添加 / 最常播放 / 文件夹；支持搜索与多列排序，音乐文件夹可拖拽排序
- 网络卷（SMB / WebDAV / NFS，经 Finder 挂载）可作为普通文件夹导入；卷名变化会自动重映射，未挂载时不会把歌曲标记为丢失；导入/扫描可取消

**播放**

- 队列、随机播放、三种循环模式（不循环 / 列表 / 单曲）
- 曲目右键「下一首播放」：插到当前曲目之后，下一次切歌优先播它
- 底部悬浮播放条：进度、音量、静音、收藏，内容从毛玻璃下滚过
- 播放列表侧栏：查看、清空、移除、拖拽排序、定位到正在播放、双击切歌
- 冷启动恢复上次的队列和当前曲目，从 0 秒开始（不自动播放）

**播放界面**

- 主窗口内整窗展开，封面取色的极光背景
- 七种频谱样式：镜像、方块、柱状、圆点、声波丝带、山峦、环形频谱（右键或设置里切换）
- 鼠标移动时出现玻璃关闭按钮，`Esc` 退出；鼠标停止移动 5 秒后，进度条和播放控制自动淡出，移动鼠标恢复

**歌单**

- 新建、重命名、删除、加入歌单；歌单名不能重复，侧栏里的歌单可以拖拽排序，歌单内的歌曲也可以拖拽调整顺序
- 歌单可以导出 / 导入 JSON，换一台机器也能带走

**系统集成**

- 控制中心、菜单栏显示「正在播放」，支持键盘媒体键
- 输出设备、采样率、声道与设备切换实时显示
- 断开 3.5mm 耳机或蓝牙耳机时自动暂停（设置 → 通用 → 耳机）
- 其他 App 开始播放时自动暂停，结束后自动继续

**界面与本地化**

- 原生 SwiftUI；macOS 26 及以上用系统液态玻璃，旧系统回退到系统材质；跟随浅色 / 深色
- 没有封面的曲目可选「首字符 + 渐变背景」占位，或切换回默认音符图标（设置 → 通用 → 封面占位）

**多语言界面**

支持 8 种界面语言：

| 界面语言 | 语言代码 |
|---|---|
| 简体中文 | `zh-Hans` |
| 繁體中文 | `zh-Hant` |
| 日本語 | `ja` |
| Deutsch | `de` |
| Français | `fr` |
| Español | `es` |
| 한국어 | `ko` |
| English | `en` |

- 默认跟随系统语言，也可以在「设置 → 通用 → 语言」里手动指定
- 切换后需要重启 App 才会生效
- 所有界面文案完整翻译，覆盖菜单、设置、播放界面、文件信息、导入导出和错误提示
- 繁体中文、日语、德语、法语、西班牙语和韩语均使用对应地区的常见术语；德语、法语、西班牙语已处理单复数

## 从源码构建

运行需要 **macOS 14+**；从源码构建需要 **完整 Xcode 26+**（本仓库用 Xcode 27.2 验证过）——命令行工具不够，SwiftData / SwiftUI 宏需要 Xcode 工具链，液态玻璃 API 也需要 macOS 26 及以上的 SDK。

```bash
git clone https://github.com/jrfeng/WhaleSong.git
cd WhaleSong
./build.sh                 # 编译 Release、生成图标、打包并本地签名
open build/WhaleSong.app
```

也可以直接用 Xcode 打开 `WhaleSong.xcodeproj`，选 `WhaleSong` scheme 后 `⌘R`。工程使用 Xcode synchronized folders，`WhaleSong/` 和 `WhaleSongTests/` 下新增的文件会自动加入对应 target，不需要重新生成工程。

跑测试：

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild -project WhaleSong.xcodeproj -scheme WhaleSong \
  -configuration Debug -derivedDataPath build/DiagDerived test
```

## 数据与隐私

- 资料库：`~/Library/Application Support/WhaleSong/WhaleSong.store`（SwiftData SQLite）
- 偏好（音量、循环、随机、界面语言）：系统 `UserDefaults`
- 不联网、无账号、无遥测；封面只读文件里自带的

## 已知限制

- 播放格式以当前 macOS 的 AVFoundation 支持为准，例如 MP3 / AAC / ALAC / WAV / AIFF / FLAC / CAF；较新的系统还可能支持 Ogg / Opus。完整列表可在「设置 → 资料库 → 支持的音频格式」查看。WMA、APE、DSD 不在支持范围内
- 格式列表由系统决定，升级 macOS 后会自动重新探测，不需要更新 App
- 没有在线曲库、歌词、封面下载
- 歌单只支持自有 JSON 格式，不能导出 M3U / XSPF
- iCloud 云端文件下载没有百分比进度（系统不提供）
- 歌曲列表暂未做分页或懒加载，曲目数量特别大的歌单或音乐文件夹在打开、搜索、排序时可能出现卡顿
- 网络卷支持仍属实验性功能，尚未经过完整测试。App 不直接实现 SMB/WebDAV 协议，而是依赖 macOS 通过 Finder 挂载的卷；建议先备份资料库再使用
- 个别高码率 Ogg/Vorbis 文件在冷启动后、首次播放前立即 seek，可能出现短暂反复静音；先播放再 seek 可避开。这是 AVFoundation 的 Ogg/Vorbis 限制，不是文件损坏
- 未做 App Store 沙盒与公证

## 相关链接

- [Releases](https://github.com/jrfeng/WhaleSong/releases) —— 下载与更新记录
- [Issues](https://github.com/jrfeng/WhaleSong/issues) —— 问题反馈
- [AGENTS.md](AGENTS.md) · [docs/agent/](docs/agent/) —— 给 AI 编码代理的开发文档

## 许可证

[GPL-3.0](LICENSE) © 2026 jrfeng
