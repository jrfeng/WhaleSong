# 设计决策记录

> 目的：避免反复走回头路。改动前先看这里；如果结论需要推翻，先和用户确认，再更新本文档。

## 一、已定决策

### 1. 主窗口用单实例 `Window`
- 现状：`WhaleSongApp` 中 `Window("Whale Song", id: "main")`；单窗口，不再支持 ⌘N 新建窗口。
- 关闭窗口后点 Dock 图标由 SwiftUI 恢复主窗口（用户实测）。
- 不要改回 `WindowGroup`，除非重新确认多窗口需求。

### 2. 播放界面是主窗口内 overlay，不是独立窗口
- 曾实现过独立 `Window` + `runModal` + 隐藏主窗口，用户要求回到主窗口内。
- 现状：`ContentView` 的 `.overlay`；打开时隐藏窗口工具栏/标题/副标题（0.3s 守护任务保持），关闭时恢复。
- 相关：窗口查找不要写死具体 identifier；优先用标题或 `main` 前缀匹配。

### 3. 播放界面的关闭按钮
- 顶部居中、液态玻璃圆形（44×44，`glassEffect(.regular.interactive(), in: .circle)`，旧系统回退材质）。
- 鼠标移动显示、静止 **1 秒** 后淡出；隐藏时不响应点击。
- 全屏时顶部留 16pt，切全屏有 0.28s 位移动画；窗口模式为 0。
- `Esc`：全屏先退全屏；否则先收播放列表，再关播放界面。

### 4. 频谱
- 数据来自 `MTAudioProcessingTap`（挂在 `AVPlayerItem.audioMix` 上），不换播放引擎。
- FFT 2048 点、24 个对数频段（40Hz–16kHz），快起慢落平滑。
- 六种样式：`mirrored`（默认）/ `blocks` / `bars` / `dots` / `ribbon` / `radial`；右键播放界面或设置切换，`player.spectrumStyle` 持久化。
- 环形频谱：封面改成圆形，射线 base `0.54×side`、extra `0.14×side`；标题上/下间距 44/22。
- 低频段保证每个频段至少 1 个 bin（否则前几列永远为 0）。

### 5. 系统媒体中心命令
- 启用 `nextTrackCommand` / `previousTrackCommand`，显式禁用 `skipForward/skipBackward`。
- 否则控制中心显示「±10 秒」而不是上一首/下一首。

### 6. 主界面不做封面取色
- 曾经用 `.tint(artworkAccent)` 让主窗口强调色/图标跟随封面，用户觉得影响面太大，**已整体撤销**。
- 取色只保留在播放界面内部（`ArtworkPalette`）。

### 7. 列表选中态用系统实现
- 曾自绘选中色（封面色），需要放弃系统 `List(selection:)`，导致方向键/⌘A/Shift 选择丢失，且「我的音乐」点击失效，**已整体 revert**。
- 系统选中色跟随系统强调色，SwiftUI 无法按窗口改；接受现状。

### 8. 应用图标用 SF Symbol 音符
- 试过两版鲸鱼图标（尾鳍、侧视鲸），用户觉得丑，最终恢复 `music.note` + 靛蓝→紫渐变方块。

### 9. 星尘粒子已移除
- 曾实现粒子频谱（从频段位置发射、随机初始透明度、速度随强度），效果不好，已删除。
- 设计思路保留在文档里，将来可重做。

### 10. 数据存储位置
- 资料库固定存放在 `~/Library/Application Support/WhaleSong/WhaleSong.store`。
- 不再保留旧应用名目录的自动迁移链；正常启动不会读取或迁移旧目录。
- 如未来确实需要迁移历史数据，应做一次性独立工具，不要放进正常启动路径。

### 11. 本地化
- String Catalog（`Localizable.xcstrings`、`InfoPlist.xcstrings`）+ `String(localized:)`。
- 源语言 `zh-Hans`，目标语言 `en`、`zh-Hant`、`ja`、`de`、`fr`、`es`、`ko`；中文原文直接当 key（不用语义 key）。
- 设置 →「通用」提供 跟随系统 / 中文（简体）/ 繁體中文 / 日本語 / Deutsch / Français / Español / 한국어 / English，写 `app.language` + `AppleLanguages`，**重启生效**，不做热切换（Foundation 在启动时定语言，swizzle `Bundle` 代价大且脆）。
- 维护方式：手工维护 catalog + `Tools/check_localization.py` 对账，不依赖 Xcode GUI 自动提取（`xcodebuild` 不回写）。

### 15. 播放界面控制区自动隐藏
- 鼠标停止移动 5 秒后，进度条 + 播放控制整体淡出；鼠标移动时恢复。
- 控制区用**条件插入**（`if controlsVisible`）而不是 `opacity(0)` 占位：这样隐藏后布局里不再占高度，上方的「封面 + 歌曲信息 + 频谱」会自然重新垂直居中；外层用 `.animation(value: controlsVisible)` 让位移和淡出同一条曲线。
- 关闭按钮的 1 秒自动隐藏与此独立。

### 16. 播放界面打开时清空窗口标题/副标题
- 底部详情视图的 `.navigationTitle` / `.navigationSubtitle` 会把文字画在窗口标题栏上，播放界面的覆盖层盖不住，于是「专辑」「艺术家」「全部曲目 – N 首 · 已选 M」会残留在播放页顶部。
- 用 `environment(\.playbackOverlayVisible, showNowPlaying)` 把状态传下去，`TrackListView` / `AlbumBrowserView` / `ArtistBrowserView` 在覆盖层打开时提供空标题和空副标题。
- 直接命令式地改 `window.title` / `window.subtitle` 无效：SwiftUI 会立刻从 navigationTitle 写回，已实测。

### 18. 隐藏控件的唤出只看窗口内移动
- 原来用 App 级 `NSEvent.addLocalMonitorForEvents(.mouseMoved)`，指针在 App 的任意窗口/区域移动都会唤出关闭按钮和控制区。
- 现在改用 `.onContinuousHover`：只有指针在播放界面内移动才唤出；离开窗口不触发。自动隐藏的 5 秒 / 1 秒逻辑不变。

### 34. 元数据乱码手动修复，不自动执行
- 默认导入/重扫不修改文本，避免把正常外文误判成乱码。
- 曲目右键「修复歌曲元数据」只处理当前选中歌曲；文件夹右键对文件夹内全部歌曲执行。
- `MetadataTextRepair` 做字符串级修复：按 Latin-1/CP1252 还原字节，再尝试 UTF-8、GB18030、Big5、Shift-JIS；候选文本的 CJK/常用字评分必须明显高于原文才替换。ASCII 前缀不参与比例；正常外文名字里的孤立变音字符不作为修复对象（要求至少两个连续非 ASCII 字符）。候选中的非 ASCII 字符必须是东亚字符或合法中文标点，`∫`、`ㄓ` 等符号出现时视为假阳性，不修复。
- 只改 SwiftData 中的 `title/artist/album/genre/composer`，不写音频文件；可重复执行，已修复的文本不会再次变化。文件信息窗口读取元数据标题时也会先做同样的字符串修复再展示，点「使用」才写入资料库。纯 `?` / `？` / `�` / `锟斤拷` 占位字段会清空，界面回退到「未知」。

### 33. 频谱 tap 常驻 item，只在播放界面可见时分析
- 每个 `AVPlayerItem` 创建时由 `AudioSpectrumTap` 挂好 `MTAudioProcessingTap`，避免播放中改 `audioMix` 导致进入/退出播放界面时卡顿。
- `NowPlayingView` 的 onAppear / onDisappear 只调用 `startSpectrumTap()` / `stopSpectrumTap()` 切换分析开关；关闭后 tap 仍在，但不拷贝 PCM、不跑 FFT。
- 切歌时新 item 创建时挂新 tap，旧 tap 只停用、不摘 `audioMix`，随旧 item 释放；`SpectrumView` 在 analyzer 变化时重新 attach 电平模型。
- 在 `replaceCurrentItem` 之前设置 `audioMix` 需要 item 已经进入播放管线；当前做法是创建 item 时设置，避免运行中重配。

### 32. 排序偏好的存储位置
- 固定选项卡的排序字段和方向存 `UserDefaults`：
  - 全部曲目、收藏、最近添加、最常播放：`trackSort.<selection.id>.key` / `.ascending`
  - 专辑：所有专辑共用 `trackSort.album.key` / `.ascending`
  - 艺术家：所有艺术家共用 `trackSort.artist.key` / `.ascending`
- 歌单和音乐文件夹可以动态增删，排序偏好存在 SwiftData 模型上：
  - `Playlist.usesDefaultOrder`、`sortKeyRaw`、`sortAscending`
  - `LibraryFolder.sortKeyRaw`、`sortAscending`
- 歌单/文件夹分支不读写 UserDefaults，避免旧 key 与数据库两套状态并存；删除歌单或文件夹时偏好随模型一起删除。

### 31. 断开耳机时暂停
- 开关 `断开耳机时暂停播放` 默认开启；关闭后不再查询 data source/IOBluetooth，并移除 data source 监听。
- 3.5mm：监听内置输出设备的 `kAudioDevicePropertyDataSource`，从 `hdpn` 变成 `ispk` 视为拔出。
- 蓝牙：`kAudioDevicePropertyTransportType` 为 Bluetooth/BluetoothLE，再用 IOBluetooth 的 Class of Device 判断耳机/耳麦；音箱、车载、HiFi 不触发。
- 只在“旧设备是同一个内置设备”或“旧设备已从设备列表消失”时暂停；手动切到其他设备不暂停。
- 只在 `player.isPlaying` 时暂停，不自动恢复。
- IOBluetooth 属于隐私敏感 API，`Info.plist` 必须有 `NSBluetoothAlwaysUsageDescription`（否则 TCC 会直接终止进程）；描述放在 `InfoPlist.xcstrings` 做中英本地化。

### 30. Core Audio 查询不能放主线程
- `AudioSessionController.refresh` 里的设备、其他 App 音频活动查询全部移到后台 `Task.detached`，主线程只接收 snapshot 并更新状态。
- 0.4.1 实际出现过主线程卡在 `AudioObjectGetPropertyData`（coreaudiod 响应慢）导致界面假死；`poll` 也改走同一条异步刷新。
- 只在输出设备变化时重装设备监听；`refresh` 用 `isRefreshing`/`needsRefresh` 做单飞合并，避免属性回调引发刷新风暴。
- 所有 HAL 调用（属性读取、监听器增删）统一走 `WhaleSong.hal` 串行队列；监听回调也在该队列，主线程只 apply snapshot。候选 PID 在主线程用 `NSWorkspace` 过滤后传给后台。
- 系统音量控制已移除：设置页不读写系统音量，音量只走 App 内部的 `player.volume`（播放条 / 播放页）。

### 29. 文件信息用独立模态窗口
- 「显示文件信息」打开 `Window("文件信息", id: "fileInfo")`（Window scene），内容在 `FileInfoWindow.swift`；打开后对窗口调用 `NSApp.runModal(for:)`，关闭前主窗口不可交互。
- 关闭按钮/红色关闭/Esc 都会 `NSApp.stopModal()`（`willCloseNotification` 兜底），避免窗口关了但模态循环还在。
- 窗口去掉 resizable/miniaturizable，尺寸固定 520×560；内容用「音频 / 文件」两张卡片 + 顶部曲目头 + 底部操作栏。

### 28. 主窗口队列的收起按钮在左缘
- `QueueView` 头部不再放关闭（xmark），收起按钮放进面板内部：`QueueView` 内容区 `.overlay(alignment: .leading)` 放 18×52 的玻璃 chevron 胶囊（无阴影），列表用 `.listStyle(.plain)` + `.listRowInsets(leading: 10)`，让行内容与按钮右侧留出和按钮左侧相同的 4pt 间距。
- 收起按钮用 `GlassPanelSurface(cornerRadius: 9, interactive: true)`（液态玻璃胶囊）；播放页的收起按钮也用同一套玻璃样式。

### 27. 两个播放列表的「定位」按钮
- 主窗口 `QueueView` 和播放页 `NowPlayingQueueView` 的头部都有「定位」：外层包 `ScrollViewReader`，行上加 `.id(track.uid)`，点击时 `proxy.scrollTo(currentTrack.uid, anchor: .center)`，让当前播放曲目进入可视区。
- 定位**不带动画**：List 懒加载时，带动画的长距离 scrollTo 容易只滚到估算位置，需要连点多次；直接跳转基本一次到位。
- 队列为空或没有当前曲目时按钮禁用。

### 26. 主窗口队列的分隔线要通到顶
- 队列左侧的分隔线不用 `HStack` 里的 `Divider`（只覆盖内容区、到不了工具栏下方），改成 NavigationSplitView 上的 `.overlay(alignment: .topTrailing)` 画 1pt 竖线，`.ignoresSafeArea(.container, edges: .top)`。
- 分隔线用 `padding(.trailing, showQueue ? 300 : 0)` + `opacity` + `.animation(.snappy(duration: 0.28), value: showQueue)`，和队列侧栏的展开/收起动画同步。

### 25. 传输按钮的命中区域在 label 内
- 播放页的圆形玻璃按钮把 `.frame(width:height:)`、`.contentShape(Circle())` 和玻璃都放在 Button 的 **label 内部**；放在 Button 外面的 `.frame` 只影响布局，命中区域仍只有图标本身，点玻璃边缘会没反应。
- 关闭按钮一直是这种写法，所以它整块圆都可点。

### 24. 播放界面的点击也重置自动隐藏计时
- 关闭按钮 1 秒、控制区 5 秒的自动隐藏，除了鼠标移动，任何左键按下（主窗口内）也会重置计时；实现用 `NSEvent.addLocalMonitorForEvents(.leftMouseDown)`，只在播放界面可见期间安装，`onDisappear` 移除。

### 23. 「下一首播放」用一次性标记
- 曲目右键「下一首播放」把目标曲目移到 `queueIndex + 1`（已在队列里就先移除再插入），并记录 `queuedNextTrackID`。
- `playNext()` 优先消费这个标记，所以随机播放、单曲循环下也能保证下一次切歌先播指定曲目；播放新列表、清空、移除该曲目时清掉标记。

### 22. 播放条的传输控制严格居中
- 播放条用「左右两栏等宽 + 中间传输区」的三段布局：两侧 `.frame(minWidth: 190 / 紧凑 90, maxWidth: .infinity)`，中间 `layoutPriority(1)`，保证「播放/暂停」按钮中心始终落在播放条中心线上（实测 1100/900/800/760/700 宽度偏差均为 0）。
- 不要用固定宽度 + 容器实测宽度反推：会让播放条按子视图宽度撑大，窄窗口下被裁切。

### 21. 播放列表（队列）拖拽排序 / 随机播放
- 主窗口右侧栏的 `QueueView` 用 `List + ForEach.onMove`（方案 A）：原生拖拽、原生插入指示线。
- 播放页 overlay 的 `NowPlayingQueueView` 同样用 `List + onMove`：整行拖拽、系统插入指示线。之前误判为 overlay 里不触发，实际是验证脚本读到了 overlay 背后的主列表。两处现在只差外观，可抽公共组件。
- 队列不再维护 `playOrder`/`orderPosition`：顺序播放时 `queueIndex` 就是播放位置；随机播放时上一首/下一首直接随机挑一个不同于当前的下标（参考 SnowPlayer 的 `getRandomPosition`），所以随机模式没有“预先排好的随机序列”。
- 拖拽后 `updatePlayPosition(from:to:)` 按 SnowPlayer 的规则更新当前下标；SwiftUI 的 `destination` 要先换算成最终下标（`destination > from ? destination - 1 : destination`）。
- 随机模式也允许拖拽：改变的是可见队列顺序，当前曲目下标跟随；下一首仍是随机挑位置。

- 手动「上一首」始终切到上一首（随机模式随机挑一个），不再有「超过 3 秒重播当前曲目」的规则；已经是第一首且不循环时保持当前播放，避免重播。
- 手动「下一首」始终前进，单曲循环只影响自动播完后的续播；队尾时循环模式回到第一首，不循环则停止。
### 19. 播放界面控制按钮的液态玻璃方案
- 底部 7 个控制按钮统一加圆形玻璃底：复用 `GlassCircleButton`（macOS 26 用 `.glassEffect(.regular.interactive())`，旧系统回退 `.regularMaterial`）。
- 尺寸：工具按钮 30pt、上一首/下一首 46pt、播放/暂停 64pt，间距 12；图标 14 / 16 / 32。
- 图标颜色不再取封面强调色：收藏激活用 `pink`，随机/循环激活用 `primary`，其余 `secondary`。
- 关闭按钮移到 `content` 的 overlay 上（空状态不显示），播放界面点击空白处会关闭播放列表。

### 17. 「正在播放」信息发布要节流
- `PlayerController` 播放时每 0.25s 回调一次观察者；`NowPlayingController` 原先只要 elapsed 差 ≥1s 就重发 `MPNowPlayingInfoCenter`，实测约 **80 次/分钟**。
- 这些写入是同步的 MediaRemote XPC，且经常紧挨着媒体键/控制中心的命令回调执行。曾出现主线程卡死、音频继续播放的事故：日志里最后一次发布在 17:18:58，之后 36 秒主线程没有任何日志，直到强制退出。
- 现在只在**切歌 / seek**（`playbackRevision`）、播放状态、队列、收藏、时长变化时发布；发布合并成一次并延迟 150ms，避开命令事务。命令启用状态、收藏高亮也只在变化时同步。
- 单元测试可注入 `publishDelay: .zero` 保持同步断言。

### 14. 侧栏图标用 inline text image
- 侧栏行的图标不要用 `Label` / `Image(systemName:)`：Mission Control 缩放窗口时，**非选中行的图片图层会被快照丢掉**（文字还在），表现为图标闪烁；选中行因为是强调色渲染反而幸存。
- 现在的做法：把 SF Symbol 先栅格化成模板 `NSImage`（`SymbolImage.raster`），再用 `Text(Image(...)) + Text("  ") + Text(title)` 放进文字流，图标跟着文字渲染器一起被快照。
- 颜色用 `.foregroundColor(.accentColor)`，与 `Label` 在侧栏里的强调色表现一致。
- 垂直对齐用 `SymbolImage.baselineOffset(for:)`：inline image 默认底部贴基线，符号高度又各不相同，按每个符号的实际高度计算偏移，让视觉中心落在文字中心。
- 选中态颜色单独处理：`SidebarView.iconColor(isSelected:)` 在「选中且 `controlActiveState == .key`」时返回白色，其余情况返回强调色——inline image 不会像 `Label` 那样自动跟随选中态变白。
- 涉及 `SidebarView` 的三组行：我的音乐 / 歌单 / 音乐文件夹。

### 13. 导入文件夹时的子文件夹询问
- 导入的文件夹里如果存在**含音乐的子文件夹**，先弹窗问「一起导入 / 仅导入当前文件夹 / 取消」，并带一个「合并文件夹」勾选框（默认勾选）。
- **勾选合并**：所有歌并进当前文件夹一条记录（递归扫描）。
- **不勾选**：根目录自己的歌进当前文件夹，每个含音乐的一级子文件夹各建一条记录并递归导入；空文件夹不建条目。
- 选择记在 `LibraryFolder.includesSubfolders`（默认 true），重新扫描沿用同一选择。
- 用 `NSAlert` + accessory view 直接在 `LibraryImporter` 里询问，因为导入入口有工具栏、菜单、拖拽三处。

### 35. 列表暂不分页
- 当前资料库规模下，不优先做「全部曲目」/歌单分页。
- 分页不是只改 `List`：还会牵涉搜索下推、本地化排序一致性、跨页选中、播放全部/随机播放的完整列表语义、offset 分页在增删时的重复/漏项。
- 若未来要做，先按 [performance.md](performance.md) 的列表分页方案评估，使用游标分页、数据库 predicate 和轻量 DTO，不要只做 UI 分页。
- 当前仍保留全量 `@Query` 的「全部曲目」/歌单页，属于已知剩余项。

### 36. 窗口关闭前清除工具栏搜索焦点
- SwiftUI 工具栏 `.searchable` 搜索框有输入且仍是 first responder 时关闭窗口，会触发：
  `Cannot remove an observer <SwiftUI.BarAppearanceBridge> for key path "displayMode" ... it is not registered as an observer`，崩溃类型为 `NSRangeException`。
- 这是 SwiftUI 内部 `BarAppearanceBridge` 的工具栏 KVO 问题；最小 SwiftUI 工程可独立复现，不是 WhaleSong 业务代码造成的。
- 当前规避：`ContentView.onDisappear` 先 `dismissSearch()`，再 `NSApp.keyWindow?.makeFirstResponder(nil)`。这一顺序实测可以避免崩溃。
- 不要移除这段清理；也不要为了“更干净”把 `.searchable` 改成自定义搜索框或移动位置，除非重新完整验证「输入 → 中文组词 → 关闭窗口」。
- `setPlaybackChromeHidden` 在隐藏工具栏前也会先 resign 搜索框，原因相同。

### 37. 高码率 Ogg/Vorbis 的首次 seek 限制
- 现象：冷启动后、首次播放前立即 seek，个别高码率 Ogg/Vorbis 文件会反复出现短暂静音；先播放再 seek 正常。
- 已排除：频谱 tap（不挂 tap 仍复现）、文件大小/码率本身（60 MB、1.7 Mbps 的 FLAC 正常）、低码率 OGG（107 kbps 正常）、Ogg 容器/编码器结构（重新编码到 288 kbps 仍复现）。
- 结论：这是 AVFoundation 对高码率 Vorbis 的首次播放前 seek 路径限制，不是 WhaleSong 的 seek 状态机或 UI 问题。
- 不要再用“延迟 seek / 播放后二次 seek / 使用实时进度二次 seek”等时序补丁；已实验均无效，且会引入额外跳变。
- 可选规避：先播放再 seek；或对问题 OGG 使用低码率/无损播放缓存；或换独立 Ogg/Vorbis 解码路径（成本高）。

## 二、被否决 / 已撤销的方向（不要再提）

| 方向 | 原因 |
|---|---|
| 主窗口跟随封面取色 | 影响面大，用户要求撤销 |
| 自绘列表/侧栏选中态 | 丢系统交互（方向键、⌘A、Shift 选择） |
| 独立播放窗口（含模态 `runModal`） | 用户要求回到主窗口内 overlay |
| 访达打开外部音频文件 | 已移除；避免无效的 `CFBundleDocumentTypes` 注册和无窗口事件处理 |
| 鲸鱼图标（尾鳍版、侧视鲸版） | 用户觉得丑 |
| 星尘粒子频谱 | 效果不好，已删除 |
| 导航栏返回按钮（`ToolbarItemPlacement.navigation`） | 会带出系统「隐藏侧栏」按钮 |
| 主界面重设计（三分栏/沉浸式/浏览优先草图） | 用户暂缓 |
| 播放界面隐藏全部 chrome + 导航工具栏并存 | 会互相冲突，最终选择「整条工具栏隐藏 + 顶部玻璃关闭按钮」 |

## 三、待定 / 未来可做

- **SMB 支持**：讨论结论——挂载型可行（`NetFS`/`mount_smbfs` + Keychain + 固定挂载点 + 启动重挂）；直连协议栈不建议。
- **主界面重设计**：草图在历史对话里（三分栏 / 沉浸式 / 浏览优先），用户暂缓。
- **频谱打磨**：环形射线长度、丝带宽度、是否重做粒子。
- **图标**：若有更好的鲸鱼设计可再尝试。
- **发版脚本**：把改版本号 + 构建 + 打 tag + 上传 Release 串起来。
