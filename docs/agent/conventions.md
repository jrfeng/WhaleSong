# 代码与 UI 约定

## 1. 语言与格式

- Swift 标准风格，4 空格缩进，类型/方法用 Swift API Design Guidelines 命名
- 注释用中文，解释「为什么」而不是「做了什么」；复杂算法（FLAC 解析、FFT、Core Audio）必须有说明
- 不引入第三方依赖（当前零依赖）
- 测试里可以 `try!`；生产代码避免 `!`，用 `try?` / `guard`

## 2. SwiftUI 模式

- 控制器用 `@MainActor @Observable final class`，通过 `.environment()` 注入，视图用 `@Environment(Type.self)`
- 视图保持「薄」：数据整理放在 computed property 或 controller，避免在 `body` 里做重 I/O
- **禁止在根视图挂全局 `.animation(...)`**：会覆盖 NavigationSplitView 的系统动画（历史上导致侧栏抖动）
- **禁止给 `NavigationSplitView` 根加 `.frame(minWidth:)`**：会逼 AppKit 在侧栏动画结束时调整窗口尺寸（抖动根因）
- 动画只挂在具体子树（`.overlay { ... }.animation(..., value:)`）或显式 `withAnimation`
- 连续动画用 `TimelineView(.animation(minimumInterval:paused:))`；需要自管相位/生命周期时用 `Task` + `@State`
- 列表/侧栏底部要放 `ListBottomSpacer()`，保证最后一行能滚到玻璃播放条上方
- 视图文件末尾加 `#Preview`，用 `previewEnvironment()` 注入依赖
- 侧栏行图标用 `Text(Image(...)).foregroundColor(.accentColor)` 内联到文字里，不要用 `Label`（原因见 decisions.md #14）

## 3. 视觉约定（用户明确要求）

- 只用原生控件与系统样式；不要自绘图标、彩色渐变占位图
- 图标用 SF Symbols；液态玻璃用 `glassEffect`，并用 `#available(macOS 26.0, *)` 回退到 `.regularMaterial`
- 播放界面是主窗口内的 overlay，不要做成独立窗口
- 深色/浅色都跟随系统，不要硬编码背景色（用 `Color(nsColor: .windowBackgroundColor)` / 材质）

## 4. SwiftData

- 模型在 `WhaleSong/Models/`，`@Model final class`；新增字段给默认值（轻量迁移）
- 视图用 `@Query(sort:)`；跨模型查询在 controller/service 里用 `FetchDescriptor`
- 保存统一 `try? context.save()`（本地库，失败通常无补救手段）
- 删除曲目要清理歌单里的 `trackIDs` 引用（`LibraryActions.deleteTracks`）
- 存储位置与旧数据迁移只在 `StoreLocation` 里处理

## 5. 并发

- 所有 controller 标注 `@MainActor`；UI 状态只在主线程改
- `MTAudioProcessingTap` 回调在实时线程：只做 memcpy/入队，禁止分配大对象、禁止锁内做重活
- FFT 在后台串行队列；结果通过锁保护后由 UI 以 30fps 读取
- `Task` 必须能被取消：在 `onDisappear` / 状态切换时 `cancel()`，避免重复叠加

## 6. 本地化

> 细节、复数规则与校验流程见 [localization.md](localization.md)。

- 用户可见字符串：`String(localized: "…")`
- 新文案要同步 `WhaleSong/Resources/Localizable.xcstrings`（英文翻译）；plist 文案用 `InfoPlist.xcstrings`
- 语言切换依赖 `AppleLanguages`，属于「重启生效」，不要在 UI 上承诺即时切换

## 7. Git

- 提交信息用英文短句（现有历史风格），一次提交只做一件事
- 不提交 `build/`、`temp/`、`DerivedData`、用户本地的 `.xcstrings` 自动改动（除非就是本次改动）
- 分支：`dev` 开发，`main` 发版合并（需用户同意）


## 6. 跨平台

- 优先使用 SwiftUI、SwiftData、AVFoundation、Foundation 等跨平台 API；核心逻辑（模型、播放、元数据、歌单处理）不要绑定 AppKit。
- macOS 专属能力（AppKit、Core Audio HAL、NSWorkspace、IOBluetooth 等）用 `#if os(macOS)` 隔离，或放到平台专属文件里；移动端提供等价实现或明确降级。
- 平台差异不要隐藏：如果本次改动只能支持 macOS、需要新增平台专属文件/依赖，或会让移动端无法编译，必须在交付说明里明确提醒人类开发者。共享核心的边界与检查命令见 [platform-boundaries.md](platform-boundaries.md)。
