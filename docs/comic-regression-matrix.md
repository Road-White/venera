# 漫画回归验收矩阵（合成样本）
基线：`cecfcd33bfb7cc93e63f376091f6ed55e7d2372a`。
所有样本均为原创虚构数据；不联网获取真实漫画、不操作用户真机或外部文件。
执行 `flutter test --reporter expanded`；新增用例可单独执行：
`flutter test test/comic_regression_storage_test.dart --reporter expanded`。

| 编号 | 验收项目 | 已有/新增覆盖 | 边界 |
|---|---|---|---|
| C01 | 源 URL / JS 导入→启用→搜索 | 独立漫画源排查任务补回归 | 实际原生导入/搜索待验 |
| C02 | 同 ID 不同源模型与详情章节顺序 | 新增 model 测试 | 不代表 JS adapter/HTTP 真调用 |
| C03 | 章节加载失败、空页、超时、切章后迟到结果、再试 | `reader_chapter_load_test.dart` | Reader 内部 ChapterLoad widget |
| C04 | 下载中断和不完整章节清单不得标成功 | `image_download_plan_test.dart` | 合成 provider，非真实网络 |
| C05 | CBZ 头部识别、章节元数据 Unicode/页数区间 | 新增测试 | 未覆盖原生 ZIP 解压、系统文件选择器；非完整 CBZ 文件 |
| C06 | 阅读历史进度、最大页数、分组与已读章节，关闭数据库重开 | 新增正常流程测试 | 非手机杀进程 |
| C07 | 两个源共享 ID 后历史仍独立 | 新增故障复现与事务迁移回归测试 | 见下文；不要为了绿灯改掉正确期望 |
| C08 | 普通删除、多选部分失败、记录保留、禁止越界/共享路径、确认取消 | `local_deletion_test.dart` | 原生 SAF 受管目录仍未覆盖 |
| C09 | 图片翻页、左右/连续阅读、狭屏、收藏、原生 CBZ 导入、冷启动恢复 | 待真实模拟器/集成验证 | 需专用模拟器和合成 PNG/CBZ；未运行 |

## 已证实缺陷 C07：源间历史覆盖

`lib/foundation/history.dart` 定义 `id text primary key`，INSERT OR REPLACE
只以 ID 唯一；`cachedHistories` 和 `_cachedHistoryIds` 同样用 ID 字符串作为键。
两个源可合法返回同一漫画 ID（模型以 sourceKey+id 区分）。在隔离临时 SQLite
内存库中提取并执行当前生产 schema 与 INSERT，先写同 ID 类型 101 页 2，
再写类型 202 页 4，实际结果只剩类型 202 一条。当前 Flutter 回归用例进一步
要求缓存、持久行、重开查询均按源隔离；修复前实际 Flutter CI job 164407978832（run 53092795659）得到 Expected 来源甲 / Actual 来源乙，79 passed / 1 failed，只有本复现失败。

本 PR 随后修复历史主键 (id,type) 与 ComicID 缓存键，关闭/重开清除原缓存。旧版有/无 chapter_group
分别按确切 schema 在单一 BEGIN IMMEDIATE 事务迁移，检查记录数；未知列、附加索引/触发器、
外键依赖或无效键拒绝迁移并回滚，不修改未知表、不声称恢复过去被覆盖的记录。
回归包含旧字段保存、异步写、源间查询/删除、幂等重开、user_version 保留，以及坏数据与未知列/索引/外键的失败回滚。Android/iOS 原生执行、在线源及真机验证均未在本任务完成。
