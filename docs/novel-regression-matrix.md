# 小说回归验收矩阵

初始基线 `cecfcd33bfb7cc93e63f376091f6ed55e7d2372a`；PR #18 已合入后同步主线 `c09de58ae187457d87def00cfa41f8c3a9dc99d2`。仅合成文本、配置及测试临时目录；不请求真实书籍、不读取用户数据。测试不改生产代码。Flutter widget 不等同真机测试或系统文件选择器。

| 编号 | 入口与断言 | 自动化 |
|---|---|---|
| N01 | 本地 TXT UTF-8 / BOM / CRLF / emoji、重复导入、收藏与进度 | novel_reader_test.dart、novel_regression_suite_test.dart |
| N02 | 配置格式、禁用/过期、合并冲突、取消确认、原子回写失败 | novel_catalog_test.dart、novel_merge_test.dart |
| N03 | URL 配置无确认不请求；取消不替换；失败保留已有配置 | novel_online_test.dart |
| N04 | OPDS 2 元数据权限、搜索编码和拒绝跨域/非法地址、显式开放 TXT 导入 | novel_opds_preview_test.dart、novel_opds_widget_test.dart、novel_opds_acquisition_test.dart |
| N05 | 合成 chapter JSON：目录、章节、标题/作者搜索、下一章取消、请求失败后重试、收藏/进度保留 | novel_online_test.dart、novel_regression_suite_test.dart |
| N06 | 同 ID 不同 source key/origin 进度独立；元数据刷新保进度；非法保存以及注入写失败保原文件 | novel_regression_suite_test.dart |
| N07 | 页码、跨页搜索、失败不推进可重试、窄屏深/浅色布局 | novel_reader_test.dart、novel_search_test.dart、novel_online_test.dart、novel_regression_suite_test.dart |
| N08 | Android 系统 URL 导入、真实授权公共 HTTPS、读章/下章、应用冷启恢复 | scripts/novel_android_e2e.py、scripts/test_novel_android_e2e.py |
| N09 | iOS URL 和 JSON Files 导入，取消/合并、重新启动 | PR #18 已合入主线，原修复的 iOS 系统导入证据独立核对；本回归 PR 未重跑系统文件选择器 |
| N10 | 198.18/19 合成 DNS 地址：index 导入后 catalog→TOC→chapter | 单元层面覆盖拒绝基准地址、模拟 transport 拒绝；完整真实 resolver 和 TLS 路径 NOT RUN |
| N11 | 漫画/小说顶部切换保留两边数据与历史且入口互不干扰 | 等重构分支完成后补 UI 回归；本 PR 不改重构文件 |

## 待复现/修复的风险（尚不能声称真实设备复现）

- N12：本地书籍正文丢失或损坏后重新导入相同 TXT。NovelStore.importBook 已有 metadata 快速路径没有核对 metadata.id 和正文文件。构造临时目录，导入文本，删除该临时正文，重新导入同 bytes，实际读取并断言正文可恢复或提供明确错误；收藏/进度不能无故丢失。还应替换 metadata.id，必须拒绝读取其他路径。当前仅源码检查，不把旧错误行为写成通过条件。
- N13：一个损坏的 metadata JSON 间接使整库 listBooks/OnlineShelfStore.list 抛异常。构造两条记录和独立损坏文件、断言健康记录仍可阅读、损坏项可见且不被静默删除。需要先确定产品错误处理策略，不能自动清理用户书籍。
- N14：PR #18 只给 downloadNovelCatalog 的初始 URL 配置导入打开固定 raw.githubusercontent.com DNS fallback；OnlineNovelClient._load 仍调用默认 fetchNovelResource，没有 fallback。若系统始终返回 198.18/19，这会表现为导入成功、随后 catalog 请求仍失败。回归应在 PR #18 或其后独立测试 checkout 上，用隔离合成 resolver 分别回传 198.18.0.1 和 198.19.0.1、再提供合法固定 hostname A 记录，完整 index→catalog→TOC→chapter，每次均需显式同意，拒绝其他域名/混合私网地址/错误 TLS、不发送 URL path 给 DNS，不接触真实主机网络配置。当前 transport mock 不替代真实 resolver，不证明已复现 PR #18 特定故障。独立 DNS 修复分支负责完整链路。

## 运行

```sh
flutter test test/novel_regression_suite_test.dart
flutter test
python3 -m unittest discover -s scripts -p 'test_novel_android_e2e.py'
```

需要单独记录实际运行结果、提交 SHA 及平台。不以 CI 排队或静态检查充当真机验收。
