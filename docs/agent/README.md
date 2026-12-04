# Agent 文档索引

给 AI 编码代理的工作文档。入口是仓库根目录的 [AGENTS.md](../../AGENTS.md)。

| 文档 | 内容 | 什么时候读 |
|---|---|---|
| [architecture.md](architecture.md) | 分层、数据流、关键文件、持久化、本地化 | 第一次接触代码库；改动跨越多个层 |
| [workflows.md](workflows.md) | 构建、测试、预览、生成工程、发版、排障 | 每次开始任务；发版前 |
| [conventions.md](conventions.md) | 代码风格、SwiftUI 模式、SwiftData、并发、UI 约定 | 写代码前 |
| [testing.md](testing.md) | 测试文件地图、运行方式、写测试的约定 | 加/改测试时 |
| [localization.md](localization.md) | String Catalog 结构、文案写法、复数、校验脚本、语言切换 | 加/改用户可见文案时 |
| [decisions.md](decisions.md) | 已定决策、被否决方向、待定项 | 想改窗口/布局/选中态/图标前必读 |
| [performance.md](performance.md) | 主线程、SwiftData 查询/写入、导入、列表性能边界 | 改数据读取、导入、列表、批量写入前 |

维护约定：改动了架构、命令、约定或方向时，同步更新对应文档；文档保持「现在时」，不写流水账。
