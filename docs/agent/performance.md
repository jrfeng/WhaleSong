# 性能与并发边界

> 目标：资料库变大、文件在外置盘/网络卷、批量导入时，主线程仍然保持可交互。
> 改动数据读取、导入、列表、批量写入之前先读本文。

## 1. 先判断是不是“重操作”

适合留在主线程：

- 单条记录的读取/写入
- 当前列表的轻量状态更新
- 少量 `fetchCount`
- UI 状态与动画

必须警惕：

- `fetch(FetchDescriptor<Track>())` 全表读取
- 为了计数而加载全部对象
- 在 `body` 里反复过滤/排序
- 对全部曲目逐一 `FileManager.fileExists`
- 目录递归扫描
- 批量 `context.insert` / `context.save`
- 加载大字段（封面 `artworkData`）
- 在全量数组上做本地化排序

不要凭感觉优化。先用 Instruments / `os_signpost` 确认瓶颈，再决定是否后台化或减少数据量。

## 2. 铁律：SwiftData 的线程边界

1. **`ModelContext` 不能跨线程**
   - 主上下文只在主线程使用
   - 不要把主上下文放进 `Task.detached`
2. **`Track` / `Playlist` / `LibraryFolder` 不是 `Sendable`**
   - 不能从一个 actor 传到另一个 actor
3. **后台数据库工作使用 `@ModelActor`**
   - 每个 actor 自带独立 `ModelContext`
   - 返回 `UUID`、`PersistentIdentifier`、DTO、`Data` 等 `Sendable` 值
4. **模型对象只在所属 actor 内使用**
   - 后台返回 ID，主线程再按 ID 取回/更新模型
5. **后台需要看到主线程未保存的改动时，先 `context.save()`**
   - 例如：主线程刚插入的 `Track` / `Folder`，随后交给 `ModelActor` 匹配
6. **后台写入失败时保留主线程兜底**
   - 导入写入有 fallback，不能因为 actor 异常就丢数据

## 3. 读取：尽量把过滤、计数、排序下推

### 3.1 用 predicate 代替全表过滤

不要：

```swift
let all = context.fetch(FetchDescriptor<Track>())
let result = all.filter { $0.isFavorite }
```

优先：

```swift
FetchDescriptor<Track>(
    predicate: #Predicate { $0.isFavorite }
)
```

当前已下推的列表：

- 收藏：`isFavorite`
- 最近添加：`addedAt > cutoff`
- 最常播放：`playCount > 0`
- 专辑：`album == name`
- 艺术家：`artist == name`
- 文件夹：`folder?.uid == folderID`

### 3.2 计数用 fetchCount

统计页、侧栏数量不要加载对象：

```swift
context.fetchCount(FetchDescriptor<Track>())
context.fetchCount(
    FetchDescriptor<Track>(predicate: #Predicate { $0.isMissing })
)
```

### 3.3 只需要部分字段时用 propertiesToFetch

列表、聚合、补齐封面时，只取需要的字段：

```swift
var descriptor = FetchDescriptor<Track>()
descriptor.propertiesToFetch = [
    \.uid, \.title, \.artist, \.album,
    \.duration, \.filePath, \.isMissing
]
```

当前歌曲列表**不主动加载** `artworkData`，封面按行懒加载。

### 3.4 按 ID 取少量曲目

不要先取全库再 `filter`：

```swift
let descriptor = FetchDescriptor<Track>(
    predicate: #Predicate { ids.contains($0.uid) }
)
```

已这样处理：

- 播放队列恢复
- `LibraryActions.tracksFor(ids:)`
- 收藏导入
- 重扫后的状态回写

### 3.5 列表计算不要重复

`TrackListView` 的 `visibleTracks` 包含过滤 + 搜索 + 排序。  
body 里只计算一次，再传给 `trackList` 和 `toolbarContent`，不要多处访问计算属性。

搜索输入有 180ms 防抖；不要在每次按键立即全量过滤。

### 3.6 `List` 懒渲染不等于数据懒加载

SwiftUI `List` 只构建可见行，但 `@Query` 仍然可能持有全部模型对象。  
评估内存时要看 `@Query` / `fetch`，不能只看 `List`。

## 4. 写入与导入

### 4.1 当前导入管线

```text
目录扫描（Task.detached）
→ 元数据读取（async AVFoundation）
→ 路径索引（LibraryImportIndexScanner，@ModelActor）
→ 批量写入（LibraryImportWriter，@ModelActor，每 100 条）
→ 丢失状态检查（LibraryStatusScanner，@ModelActor）
→ 主线程更新进度 / 兜底
```

要点：

- 目录枚举用 `Task.detached(priority: .userInitiated)`
- 索引、新曲目插入、已有元数据更新都在后台 actor
- 主线程只负责 `progress`、`folder.lastScanAt` 和必要的 UI 状态
- 批量大小：`LibraryImporter.importSaveBatchSize = 100`
- 不要在每个文件后 `save()`；也不要一次导入几万条后才 save

### 4.2 丢失状态

后台 `LibraryStatusScanner` 负责文件存在性检查：

- 全库扫描：`scan()`
- 单文件夹重扫：`scan(folderID:)`
- 只返回状态变化的 `UUID`
- 主线程只更新变化项并保存

不要重新在主线程写：

```swift
for track in folder.tracks { track.exists ... }
```

### 4.3 队列恢复

`PlayerController.restoreLastSession()`：

- 只查队列 UUID，不 fetch 全库
- 先完成卷路径重映射，再恢复
- 当前曲目优先按 `currentTrackID`，旧版本回退到路径
- 恢复位置会 `seek`，并做 `max(0, min(position, duration))`
- 播放进度：暂停、seek、播放中每 5 秒保存

不要改回“全表 fetch 后按 ids 过滤”，也不要只恢复 `currentTime` 而不 seek。

## 5. UI 侧的当前策略

| 页面 | 策略 |
|---|---|
| 全部曲目 / 歌单 | 仍是全量 `@Query`（已知剩余项） |
| 收藏 / 最近 / 最常播放 / 专辑 / 艺术家 / 文件夹 | predicate 在数据库层过滤 |
| 歌曲列表 | 部分字段 + 封面懒加载 |
| 侧栏 | 不再常驻 `@Query tracks`；收藏导出时按需查询 |
| 设置统计 | `fetchCount` |
| 专辑/艺术家浏览 | `AlbumSummaryLoader` / `ArtistSummaryLoader` 后台聚合成 summary |
| 歌单 JSON 导入 | `PlaylistTrackMatcher` 后台匹配，只返回 UUID |

专辑/艺术家 summary 目前在这些时机刷新：

- 页面首次出现
- 导入结束（`isImporting == false`）

元数据修复等外部修改不会实时刷新页面；需要时重新进入页面。  
如果以后要求实时同步，应增加明确的资料库变更通知，而不是重新引入全量 `@Query`。

## 6. 暂不做的事

### 列表分页

当前规模暂不做分页。原因和未来方案见 [decisions.md](decisions.md) 的「列表暂不分页」。

如果以后要做，至少需要同时处理：

- 数据库排序与 `localizedStandardCompare` 的一致性
- 搜索下推
- 游标分页（不要纯 offset）
- 播放全部/随机播放的完整列表语义
- 跨页选中

### 数据库索引

当前没有显式的 `album` / `artist` / `isFavorite` / `folder` 索引。  
SwiftData 索引受系统版本和 schema 迁移限制，不能随手加；需要单独评估。

### 强制退出进度

正常暂停/seek/切歌会保存；强制退出仍可能丢最多约 5 秒。

### 剩余的兜底全表查询

以下路径只在异常/旧数据兜底时走全表，正常路径不应新增类似写法：

- `PlayerController.restoreLastSession` 的 predicate 失败兜底
- `LibraryActions.removeFolder` 的路径兜底
- 歌单 JSON 匹配的全库读取（在后台 actor 内）

## 7. 代码模板

后台扫描：

```swift
@ModelActor
private actor FooScanner {
    func scan() throws -> [FooChange] {
        modelContext.rollback()
        var descriptor = FetchDescriptor<Track>()
        descriptor.propertiesToFetch = [\.uid, \.filePath]
        let tracks = try modelContext.fetch(descriptor)
        // 只返回 Sendable 结果，不返回 Track
        return []
    }
}
```

主线程应用：

```swift
let changes = try await scanner.scan()
applyChanges(changes)
```

## 8. 改动前检查清单

- [ ] 这个操作是否会在主线程 fetch 全表？
- [ ] 是否能改成 predicate / fetchCount / propertiesToFetch？
- [ ] 是否为了计数或聚合加载了完整对象和封面？
- [ ] 后台数据库操作是否用 `@ModelActor`，而不是主上下文？
- [ ] 是否把非 Sendable 的 `@Model` 对象跨 actor 传递？
- [ ] 后台读取前是否需要先保存主上下文？
- [ ] 批量写入是否合并 save，而不是逐条 save？
- [ ] 后台写入失败是否有主线程兜底？
- [ ] 列表是否在 body 中重复过滤/排序？
- [ ] 是否引入了全量 `@Query`，而 predicate 就能表达？
- [ ] 改动后是否跑了 `check_platform_boundaries.py` 和相关测试？

## 9. 相关文档

- [decisions.md](decisions.md) — 列表分页、窗口、UI 取舍
- [conventions.md](conventions.md) — SwiftData 与并发基本约定
- [architecture.md](architecture.md) — 数据流和关键文件
- [testing.md](testing.md) — 测试地图
