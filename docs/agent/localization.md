# 本地化

> 目标：用户可见文案全部可翻译；当前源语言 `zh-Hans`，目标语言 `en`、`zh-Hant`、`ja`、`de`、`fr`、`es`、`ko`。
> 相关代码：[`AppLanguage.swift`](../../WhaleSong/Utilities/AppLanguage.swift)、[`SettingsView.swift`](../../WhaleSong/Views/SettingsView.swift)、[`check_localization.py`](../../Tools/check_localization.py)。

## 1. 现状

| 项 | 值 |
|---|---|
| 源语言 | `zh-Hans` |
| 目标语言 | `en`、`zh-Hant`、`ja`、`de`、`fr`、`es`、`ko` |
| 文案文件 | `WhaleSong/Resources/Localizable.xcstrings`（281 条，其中 8 条带复数） |
| plist 文案 | `WhaleSong/Resources/InfoPlist.xcstrings`（版权、`CFBundleName`、`CFBundleDisplayName`） |
| 编译器提取 | `SWIFT_EMIT_LOC_STRINGS = YES` |
| 语言切换 | 设置 →「通用」→ 语言，写入 `AppleLanguages`，**重启生效** |

**不翻译**：品牌名 `Whale Song`、格式/单位（`FLAC`、`kHz`、`kbps`）、SF Symbol 名、JSON 数据键、文件路径、`UserDefaults` key、`#Preview` 里的示例数据、测试断言消息。

## 2. 工程配置

工程使用 synchronized folders，`WhaleSong/Resources` 下的 `.xcstrings` 会自动进入 Resources。工程级设置通过 Xcode 或 `project.pbxproj` 维护：

- `developmentRegion = "zh-Hans"`，`knownRegions = (en, "zh-Hans", "zh-Hant", "ja", "de", "fr", "es", "ko", Base)`
- `LOCALIZATION_PREFERS_STRING_CATALOGS = YES`
- 两个 `.xcstrings` 保持在 `WhaleSong/Resources`；新增/移动资源文件通常无需改工程
- `Info.plist` 显式写了 `CFBundleDevelopmentRegion = zh-Hans`

## 3. 写文案的六种情形

| 情形 | 写法 | 原因 |
|---|---|---|
| SwiftUI 里直接给字面量 | `Text("全部曲目")`、`.help("收藏")` | 编译器自动提取 |
| 先存成 `String`（枚举 label、模型回退、错误消息、`NSOpenPanel`、`MPRemoteCommand.localizedTitle`） | `String(localized: "全部曲目")` | `String` 变量走 `StringProtocol` 重载，会变 verbatim |
| 组件参数（`EmptyStateView`） | 属性类型用 `LocalizedStringKey` | `Text` / `Label` / `Button` 都有对应重载 |
| 条件文案 | `String(localized: cond ? "收藏" : "取消收藏")` | 直接给 `.help(cond ? "A" : "B")` 的提取/重载行为不稳定 |
| 拼接句 | 合成**一句** format 字符串 | `+`/`+=` 拼接无法翻译语序 |
| 同一个中文在不同场景要不同英文 | 带作用域的 key（`sidebar.albums`），并在 catalog 里显式给出 `zh-Hans` 值 | 中文当 key 时一个 key 只能有一种英文 |

现有作用域 key：`sidebar.albums`、`sidebar.artists`、`settings.tab.playback`（因为「专辑」「艺术家」「播放」在排序菜单/按钮里要单数或 `Play`）。

写进数据库的默认名（`新歌单`、`未命名歌单`、`导入的歌单`）在**创建时**按当前语言定格，之后不随界面语言变化。

## 4. 复数、占位符

- Swift 插值会被提取成格式占位符：`Int` → `%lld`，`String` → `%@`；`"%lld 首"` 就是 `"\(count) 首"` 的 key
- 带计数的文案在 catalog 里用 `variations.plural.one / other`，编译产物是 `Localizable.stringsdict`
- 多参数用位置参数（`%1$@`、`%2$lld`），翻译可以自由调语序
- 目前 8 条复数：`%lld 首`、`%lld 次`、`%lld 声道`、`播放列表（%lld 首）`、`从资料库删除 %lld 首曲目？`、`已导入「%@」：匹配 %lld 首`、`已导出「%@」：%lld 首`、`移除「%@」…%lld 首曲目的资料库记录…`
- **限制**：String Catalog 的一条字符串只有一个复数维度，同一句里两个独立计数不能各自变单复数。这类句子英文侧改用不依赖名词单复数的措辞（如 `matched %2$lld, skipped %3$lld`），或在代码里拆成两段 `Text` 相加

## 5. 维护 catalog（最大的坑）

**`xcodebuild` 不会把新提取的 key 回写进 `.xcstrings`**（只有 Xcode GUI 会）。所以：

1. 改代码后先构建，拿到编译器实际产出的 key：
   ```bash
   DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
     xcodebuild -project WhaleSong.xcodeproj -scheme WhaleSong \
     -configuration Debug -derivedDataPath build/LocDerived build
   grep -rh '"key"' build/LocDerived --include="*.stringsdata" | sort -u
   ```
   `.stringsdata` 是 JSON，`tables.Localizable[].key` 就是运行时查找的 key（含 `%lld` / `%@`），和后端源码里的字面量一一对应。
2. 在 `Localizable.xcstrings` 里补上条目（`extractionState` 用 `manual`，避免被 Xcode 标成 stale）。
3. 再构建一次，让 catalog 编译进 bundle，然后跑校验。

注意：在 Xcode 里构建会自动改写 `.xcstrings`（重排格式、把 `CFBundleName` / `CFBundleDisplayName` 之类加进 `InfoPlist.xcstrings`、把状态标成 `new` / `needs_review`）。**提交前看一眼 diff**，确认只包含本次文案；其余噪音不要夹带。

## 6. 校验

```bash
python3 Tools/check_localization.py --derived-data build/LocDerived
```

检查项：

- 每条 entry 都有 `en`、`zh-Hant`、`ja`、`de`、`fr`、`es`、`ko`（复数要 `one` + `other`）
- 翻译与 key 的格式占位符序列一致（`%lld` / `%@` / 位置参数）
- catalog 与编译器提取的 key 对账：源码有而 catalog 没有 → 错误；catalog 有而源码不再引用 → 警告
- 退出码非 0 即失败，可挂到 CI

脚本里 `MANUAL_KEYS` 记录了两条**运行时才查找、编译器提取不到**的 key（`显示播放列表`、`取消静音`，来自三元表达式里的 `String(localized:)`）——它们必须留在 catalog 里。

## 7. 界面语言切换

`AppLanguage`（`WhaleSong/Utilities/`）：

| 选择 | 写入 |
|---|---|
| 跟随系统 | 删除 `app.language` 与 `AppleLanguages` |
| 中文（简体） | `app.language = chinese`、`AppleLanguages = ["zh-Hans"]` |
| 繁體中文 | `app.language = traditionalChinese`、`AppleLanguages = ["zh-Hant"]` |
| 日本語 | `app.language = japanese`、`AppleLanguages = ["ja"]` |
| Deutsch | `app.language = german`、`AppleLanguages = ["de"]` |
| Français | `app.language = french`、`AppleLanguages = ["fr"]` |
| Español | `app.language = spanish`、`AppleLanguages = ["es"]` |
| 한국어 | `app.language = korean`、`AppleLanguages = ["ko"]` |
| English | `app.language = english`、`AppleLanguages = ["en"]` |

- Foundation 在**进程启动时**读取 `AppleLanguages`，所以切换后必须重启；设置页会弹窗，`AppLanguage.relaunch()` 用 `open -n` 重开
- 选项名称用各自语言显示（`中文（简体）` / `繁體中文` / `日本語` / `Deutsch` / `Français` / `Español` / `한국어` / `English`），只有「跟随系统」跟随界面语言
- 系统「关于」面板、访达简介读的是 `Info.plist` 的 `NSHumanReadableCopyright`，它由 `InfoPlist.xcstrings` 翻译，和自定义的「设置 → 关于」页无关
- 单元测试：`WhaleSongTests/AppLanguageTests.swift`（写 `AppleLanguages` 时只看 App 自己的持久化域，避免 `UserDefaults.standard` 回落到系统值）

## 8. 添加新语言

1. 在 `Tools/translations/<lang>.json` 里按 `{"locale": "<lang>", "strings": {...}, "info": {...}}` 准备完整翻译
2. 跑 `python3 Tools/apply_translation.py Tools/translations/<lang>.json`，同时写入两个 catalog
3. 在 Xcode 工程的 `knownRegions` 或 target 的 Localizations 里加入 `<lang>`
4. 把 `<lang>` 加入 `Tools/check_localization.py` 的 `TARGET_LANGUAGES`
5. 构建 + 跑校验脚本；用 `-AppleLanguages '(<lang>)'` 启动 App 目检

## 9. 常见故障

| 现象 | 原因 / 解法 |
|---|---|
| 某条文案在英文下还是中文 | 大概率是 `String` 变量没走 `String(localized:)`，或 key 与 `.stringsdata` 里的不一致（拿 key 去 `en.lproj/Localizable.strings` 里 grep） |
| `xcodebuild` 后 catalog 没变化 | 预期行为，见第 5 节；要么手动补，要么用 Xcode GUI 构建一次 |
| Xcode 每次构建都改 `.xcstrings` | 正常，提交前确认 diff 只含本次文案 |
| 警告 “Not all languages format percentages…” | 别用 `"\(n)%"`，用 `Text(value, format: .percent.precision(.fractionLength(0)))` |
| `InfoPlist.xcstrings` 缺 en 报错 | Xcode 自动加了 `CFBundleName` / `CFBundleDisplayName`，补 `en = "Whale Song"` 即可 |
| 校验报“僵尸 key” | 文案删了但 catalog 还在；删条目（注意先确认别的文件没在用） |
| 切了语言没反应 | 必须重启；`defaults read <bundle-id> AppleLanguages` 确认写入 |
| 运行时报 `sandbox-exec: Operation not permitted`（受限沙箱环境） | 宏展开需要执行子进程；在受沙箱限制的终端里加 `OTHER_SWIFT_FLAGS='$(inherited) -disable-sandbox'`，仅本地绕过，不要提交 |

## 10. 相关文件

| 文件 | 作用 |
|---|---|
| `WhaleSong/Resources/Localizable.xcstrings` | 全部界面文案 |
| `WhaleSong/Resources/InfoPlist.xcstrings` | plist 用户可见字符串 |
| `WhaleSong/Utilities/AppLanguage.swift` | 语言枚举、持久化、`AppleLanguages` 写入、重启 |
| `WhaleSong/Views/SettingsView.swift` | 「通用」页的语言选择与重启提示 |
| `Tools/check_localization.py` | 覆盖率 / 占位符 / key 漂移校验 |
| `project.pbxproj` | `developmentRegion`、`knownRegions`、资源例外 |
| `WhaleSongTests/AppLanguageTests.swift` | 语言映射与持久化测试 |
