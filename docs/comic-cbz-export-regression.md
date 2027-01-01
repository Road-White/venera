# C05 漫画 CBZ 分章导出回归

旧逻辑复现实证：[Flutter CI 53093444796](https://github.com/Road-White/venera/actions/runs/53093444796/job/164410024078)。
测试使用六张脚本生成的原创 1×1 RGB PNG（文件实际存在，路径含中文、空格、`#`、`%`）。
从原导出入口提取同一 staging 代码，只将章节图片查找替换为合成 fixture；不调用 native ZIP 压缩。

旧代码两个用例均失败（其他 74 项通过）：

- LocalManager 返回的原始 `file://` 前缀路径，分章导出误当作本地路径读，触发 PathNotFoundException。
- 即使直接绝对路径使文件拷贝成功，第一章 3 页、第二章 2 页，实际 metadata 为 1–3、2–3，正确应为 1–3、4–5。

修复仅改变累计页数和文件路径解析；`file://` 后保留原始路径，不按 URI 编解码，章less 与章级导出共用路径函数。
实际 staging 回归核对每张页图及封面字节、metadata JSON、ComicInfo XML，并包含章less 的正常流程。

执行：`flutter test test/comic_regression_cbz_export_test.dart --reporter expanded`。
系统文件选择、原生 ZIP 压缩与实际 CBZ 再导入、模拟器/真机仍待验收，不能据本结果宣称全流程通过。
