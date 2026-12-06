# AGENTS.md · 给 AI 编码代理的工作说明

> 这是本仓库给编码代理（agent）的入口文档。**开始任何任务前先读本文件**，再按需读 `docs/agent/` 下的细分文档。
> 人类读者看 [README.md](README.md)（英文）或 [README.zh-Hans.md](README.zh-Hans.md)（中文）即可。

## 1. 先读顺序

1. 本文件（约束 + 命令 + 验证清单）
2. [docs/agent/architecture.md](docs/agent/architecture.md) —— 代码结构与关键文件
3. [docs/agent/workflows.md](docs/agent/workflows.md) —— 构建 / 测试 / 发布 / 排障
4. [docs/agent/conventions.md](docs/agent/conventions.md) —— 代码与 UI 约定
5. [docs/agent/platform-boundaries.md](docs/agent/platform-boundaries.md) —— 共享核心与 macOS 专属代码边界
6. [docs/agent/testing.md](docs/agent/testing.md) —— 测试套件地图
7. [docs/agent/localization.md](docs/agent/localization.md) —— 本地化：String Catalog、写作规则、校验
8. [docs/agent/decisions.md](docs/agent/decisions.md) —— 已定的设计决策与被否决的方向（避免重复踩坑）
9. [docs/agent/performance.md](docs/agent/performance.md) —— 主线程、SwiftData 查询/写入、导入与列表性能边界

## 2. 项目一句话

Whale Song（鲸歌）：macOS 本地音乐播放器，SwiftUI + SwiftData + AVFoundation + Core Audio，全部数据在本机。

- 仓库：<https://github.com/jrfeng/WhaleSong>
- 本地工作区：`~/Documents/WhaleSong`
- 版本：见 Xcode build settings 的 `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION`
- 部署目标：macOS 14.0（运行）；构建需要完整 Xcode 26+（本机 Xcode 27.2）

## 3. 硬约束（违反会直接失败或返工）

1. **命令行构建必须带 `DEVELOPER_DIR`**：
   ```bash
   DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild ...
   ```
   否则 SwiftData / SwiftUI 宏会报 `external macro implementation type ... could not be found`。
2. **工程使用 Xcode synchronized folders**：`WhaleSong/`、`WhaleSongTests/` 是同步目录，新增/删除源文件会自动加入对应 target，不需要重新生成 `project.pbxproj`。只有新增 target、资源例外、entitlement 或 build setting 时才改工程文件。
3. **分支约定**：日常开发在 `dev`，**`dev` 的推送由代理自行决定**；`main` 只在发版时合并，**合并前必须得到用户明确同意**。
4. **AI 提交身份**：提交时用 `git -c user.name="AI-Assistant" -c user.email="$(git config user.email)" commit -m "…"`。`user.name` 固定为 `"AI-Assistant"`，`user.email` 保持仓库已有邮箱；不要改全局/仓库配置，也不要把邮箱写死。
5. **UI 用原生 SwiftUI**：`NavigationSplitView`、`List(selection:)`、`Form`、工具栏、SF Symbols。不要自绘图标、不要彩色渐变占位图（用户明确要求过）。
6. **不要动已验证的窗口行为**：见 [decisions.md](docs/agent/decisions.md)，尤其是「播放界面是主窗口内 overlay」「主窗口是单实例 `Window`」「不要给根视图加 `.frame(minWidth:)` / 全局 `.animation`」。
7. **优先保证跨平台**：新增/修改代码尽量使用 SwiftUI、SwiftData、AVFoundation、Foundation 等跨平台 API。必须使用 AppKit、Core Audio HAL、NSWorkspace、IOBluetooth 等 macOS 专属能力时，用 `#if os(macOS)` 隔离，或为移动端提供等价实现。
   **如果本次改动暂时只能支持 macOS、会降低跨平台能力，或需要新增平台专属文件/依赖，必须在汇报中明确提醒人类开发者，不要静默引入。**
8. **改代码前先确认方案**：任何代码修改前，先给出技术方案、影响文件、执行步骤和验证方式，等人类开发者明确确认后再开始修改。只读调查和实验方案的讨论可以先进行。
9. **BUG 修复确认后再提交**：BUG 修复类需求不要改完直接 commit。先完成构建/测试，并让人类开发者实际复现确认 BUG 已修复；只有人类明确确认后，才能提交。

## 4. 常用命令

```bash
cd ~/Documents/WhaleSong

# 开发构建 + 打包（Release + 图标 + ad-hoc 签名）
./build.sh
open build/WhaleSong.app

# 测试（当前 132 个用例）
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild -project WhaleSong.xcodeproj -scheme WhaleSong \
  -configuration Debug -derivedDataPath build/DiagDerived test

# 新增源文件无需命令；Xcode 和 xcodebuild 会自动扫描同步目录

# 平台边界：共享核心不能引入 AppKit / Core Audio HAL 等
python3 Tools/check_platform_boundaries.py

# 独立探针：验证 MTAudioProcessingTap 能取到 PCM（调频谱时用）
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcrun swift Tools/audio_tap_probe.swift <音频文件> 8
```

## 5. 完成前自检

- [ ] `./build.sh` 成功，`build/WhaleSong.app` 能启动
- [ ] `xcodebuild test` 全绿（当前 132 个）
- [ ] 新增/删除源文件无需改工程；必要时确认同步目录已生效
- [ ] 新增代码是否跨平台；macOS 专属 API 是否已隔离，或已在汇报中说明平台限制
- [ ] 共享核心改动后跑过 `python3 Tools/check_platform_boundaries.py`
- [ ] 没有引入全局 `.animation` / 根视图固定尺寸（会复现侧栏抖动）
- [ ] 用户可见文案走 `String(localized:)`，并更新 `Localizable.xcstrings`
- [ ] BUG 修复类改动已等人类确认修复后再提交
- [ ] 只提交本次改动，不夹带无关文件（例如别人正在改的 `InfoPlist.xcstrings`）
- [ ] 数据读取/导入/列表性能改动是否符合 [performance.md](docs/agent/performance.md)
- [ ] 发版时 `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` 与两份 README 的 `version` 徽章已同步更新

## 6. 目录速查

| 路径 | 内容 |
|---|---|
| `WhaleSong/WhaleSongApp.swift` | App 入口、ModelContainer、场景与命令 |
| `WhaleSong/Models/` | `Track` / `Playlist` / `LibraryFolder` / 枚举 |
| `WhaleSong/Services/` | 播放、导入、系统媒体中心、音频会话、频谱、iCloud、歌单 JSON |
| `WhaleSong/Views/` | 主窗口、播放界面、频谱、队列、设置、专辑/艺术家浏览 |
| `WhaleSong/Utilities/` | 格式化、存储位置、窗口重建、播放条高度、打开文件协调、语言 |
| `WhaleSong/Resources/` | `Info.plist`、`AppIcon.icns`、String Catalogs |
| `WhaleSongTests/` | 13 个测试文件、132 个用例 |
| `Tools/` | 图标绘制、音频 tap 探针、校验脚本 |
| `docs/agent/` | 这套代理文档 |

## 7. 与用户协作

- 用户偏好简洁、可验证的改动
- **任何代码修改前先给技术方案和执行步骤，等人类确认后再动手**
- **BUG 修复完成后先不 commit，等人类实际确认修复后再提交**
- 大改前先给方案/草图，确认后再动手
- 用户对**视觉**很敏感：改 UI 时优先原生样式，别自创风格
- 发版、合并 `main`、改 bundle id、删除用户数据等操作必须先问
- 汇报时给出：改了什么、为什么、如何验证、遗留什么
