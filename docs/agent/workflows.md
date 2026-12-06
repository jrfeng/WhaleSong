# 工作流

## 1. 环境

- 运行 macOS 14+；构建需要完整 Xcode 26+（本机 `/Applications/Xcode.app`，27.2）
- 所有命令行构建/测试都带：
  ```bash
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
  ```
- 工程使用 Xcode synchronized folders：`WhaleSong/` 与 `WhaleSongTests/` 下的文件自动加入对应 target

## 2. 日常构建

```bash
cd ~/Documents/WhaleSong
./build.sh                 # Release 构建 + 生成 AppIcon.icns + 拷贝到 build/ + ad-hoc 签名
open build/WhaleSong.app
```

`build.sh` 依次：`Tools/make_icon.swift` 出图标 → `sips`/`iconutil` 生成 icns → `xcodebuild -configuration Release` → 拷贝产物 → `codesign --force --deep --sign -`。

## 3. 测试

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild -project WhaleSong.xcodeproj -scheme WhaleSong \
  -configuration Debug -derivedDataPath build/DiagDerived test
```

- 当前 132 个用例，全绿才算完成
- 只跑某个用例：
  ```bash
  ... test -only-testing:WhaleSongTests/SpectrumAnalyzerTests
  ```
- 测试会启动 App 宿主；跑完清理残留进程：
  ```bash
  pkill -9 -f "DerivedData.*WhaleSong.app/Contents/MacOS" 2>/dev/null
  ```

## 4. 预览

Xcode 打开 `WhaleSong.xcodeproj`，任意 `Views/*.swift` 末尾有 `#Preview`，`⌥⌘↩` 打开画布。预览依赖 `WhaleSong/Previews/PreviewSupport.swift` 的内存容器与 `previewEnvironment()`。

## 5. 新增/删除源文件

直接在 `WhaleSong/` 或 `WhaleSongTests/` 下新增/删除文件即可；Xcode 和 `xcodebuild` 会通过 synchronized folders 自动更新 target membership。

不需要重新生成 `project.pbxproj`，也不要再引入旧的工程生成脚本。只有新增 target、资源例外、entitlement 或 build setting 时才修改工程文件。

## 6. 本地化

写作规则、复数与校验细节见 [localization.md](localization.md)。最小流程：

1. 新文案按 `localization.md` 第 3 节的规则写（字面量直接写，`String` 变量用 `String(localized: "…")`）
2. 构建后从 `.stringsdata` 取实际 key，补进 `WhaleSong/Resources/Localizable.xcstrings`
3. `python3 Tools/check_localization.py --derived-data build/LocDerived` 必须通过
4. 语言切换在设置 →「通用」页（`AppLanguage`），写入 `AppleLanguages`，**重启生效**

注意：**`xcodebuild` 不会回写 catalog**，只有 Xcode GUI 会（还会改写格式）；提交前确认 `.xcstrings` 的 diff 只包含本次文案。

## 7. 提交身份

AI 提交时用一次性 `-c` 覆盖作者名，不要改全局或仓库配置：

```bash
git -c user.name="AI-Assistant" -c user.email="$(git config user.email)" commit -m "message"
```

- `user.name` 固定为 `AI-Assistant`
- `user.email` 使用仓库已有的邮箱（用 `$(git config user.email)` 读取），不要写死、不要修改配置
- 合并、打 tag 等其它 git 操作不需要覆盖身份

## 8. 代码修改与 BUG 修复流程

1. 先定位问题，说明技术方案、影响文件、执行步骤和验证方式
2. 等人类开发者明确确认方案后，再修改代码
3. 修改完成后构建并跑相关测试
4. BUG 修复类需求**先不 commit**，把验证步骤交给人类开发者复现
5. 人类确认 BUG 真的修复后，再提交

不要跳过方案确认，也不要在 BUG 尚未被人类确认修复时直接提交。

## 9. 发版

前置：`dev` 上功能完成、测试全绿、**用户明确同意发版**。

版本号的唯一来源是 Xcode build settings：`MARKETING_VERSION`（显示版本）和 `CURRENT_PROJECT_VERSION`（Build）。发版时同时更新这两项，以及两份 README 顶部的 `version` 徽章（`README.md` 英文、`README.zh-Hans.md` 中文）。`Info.plist` 通过 `$(MARKETING_VERSION)` / `$(CURRENT_PROJECT_VERSION)` 自动取值，不要再手写版本号。

```bash
# 1) 合并 dev -> main
git checkout main && git merge --no-ff dev

# 2) 改版本号
#    WhaleSong.xcodeproj: MARKETING_VERSION / CURRENT_PROJECT_VERSION（Xcode General 页也可改）
#    README.md / README.zh-Hans.md: version badge（badge/version-X.Y.Z-blue）

# 3) 构建并确认版本
./build.sh
plutil -p build/WhaleSong.app/Contents/Info.plist | grep -E "CFBundleShortVersionString|CFBundleVersion"

# 4) 测试
DEVELOPER_DIR=... xcodebuild ... test

# 5) 打标签并推送
git tag -a vX.Y -m "Whale Song X.Y"
git push origin main
git push origin dev
git push origin vX.Y

# 6) 打包并上传 GitHub Release
ditto -c -k --keepParent build/WhaleSong.app build/WhaleSong-X.Y.zip
# 用 GitHub API 创建 release 并上传 asset（或网页手动上传）
```

Release notes 使用中英双语：**英文在前，中文在后**。

README 默认英文：`README.md`；中文版本为 `README.zh-Hans.md`。

发布记录（0.1、0.2 的 Release 链接）在 README 底部。

## 10. 排障

| 现象 | 原因 / 解法 |
|---|---|
| `external macro implementation type 'SwiftDataMacros...' could not be found` | 没设 `DEVELOPER_DIR`，或指向了 CLT |
| 新加的文件报 `cannot find ... in scope` | 文件不在 synchronized folder 内，或 Xcode 尚未刷新目录；确认路径后重开工程/重新构建，不要跑已删除的生成脚本 |
| 侧栏展开动画末端抖动 | 根视图加了 `.frame(minWidth:)` 或全局 `.animation`；见 decisions.md |
| 测试宿主进程残留 | `pkill -f "DerivedData.*WhaleSong.app"` |
| 资料库看起来空了 | 检查 `~/Library/Application Support/WhaleSong/`；`StoreLocation` 会迁移旧目录 |
| 曲目数比预期少 / 文件夹对不上 | 可能同时跑了两个不同构建的实例（例如 Xcode DerivedData 里的旧 build 和 `build/` 里的新 build）写同一个 store，模型 schema 不一致会互相打架。只保留一个实例；必要时从 `~/Library/Application Support/WhaleSong` 的备份恢复 |
| 控制中心显示 ±10 秒按钮 | `NowPlayingController` 里 `skipForward/skipBackward` 必须显式 `isEnabled = false` |
| 播放界面顶部出现「隐藏侧栏」按钮 | 不要在播放界面用导航栏 toolbar item；见 decisions.md |
