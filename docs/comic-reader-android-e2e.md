# 漫画原生端往返回归 C09（已接入专用CI，待首次执行）

独立脚本：`scripts/comic_reader_android_e2e.py`。
先运行 `python3 -m unittest discover -s scripts -p test_comic_reader_android_e2e.py`。
此六个纯 Python helper 用例已通过（不是 Android E2E）。

## 集成方式

当前基线 6ec4a94 已合入漫画/小说顶部 mode switch。Android APK verification 的 comic-reader-e2e 使用同一 build artifact（校验 SHA256），
新开 **全新专用** GitHub hosted API35 x86_64 AVD `venera-ci-test`，复用当前
`android_emulator_smoke.sh` 的开机/安装/前台同 PID 门槛。
先运行 helper unit tests，再执行：

```bash
bash scripts/android_emulator_smoke.sh android-test-apks android-test-output
python3 scripts/comic_reader_android_e2e.py android-test-output/comic-reader
```

单独 emulator job/新 AVD：不能在 Local Deletion 或 Novel E2E 已写记录的同一 App 上运行。
保留整个 output folder（失败也上传），应记录 workflow source SHA 和 APK metadata。
如果绑定的模拟器不符、初始库非空或 UI 控件不能唯一识别，立即失败保留 evidence，
禁止跳过 gate、清除真实用户 App、删除设备数据、点击未知系统弹窗或用真实漫画。

目前 mode refactor 代理确认冷启 Comics + Home，Local/Import/Favorites/History 旧入口保持。
首次真实执行可能需要按实际 UI XML 校准**明确可验证的**控件，不用模糊坐标绕过。

## 目标验收

1. 生成唯一名合成 CBZ（三张独立纯色 PNG、封面、metadata，CRC 及字节 SHA），
   只推送到临时 AVD Download 下全新文件；用系统 DocumentsUI 选中**精确名称**。
2. 从 Favorites 创建本轮独立收藏夹，Comics Home → Import → An archive file → Add to favorites
   选该夹 → Select，核对 Local 库仅一册，真正读第一页。
3. 默认 gallery LTR，验证可见页码 1/3 与截图中央 RGB（不是仅凭页码），
   发真实触控翻页，验证 2/3 和第二张原创 PNG。
4. 等待 app 既有1秒历史 debounce，再仅停止合成测试 AVD 上的目标 Venera package；
   实际新 PID 后确认同名收藏仍存在、重新打开 Local 册恢复 2/3 及正确颜色。
5. 检查 logcat 无 Venera ANR/fatal/Unhandled Flutter exception；全部通过才写 PASS。

本地漫画的单张图片收藏当前由生产 Reader 明确拒绝，故这里测整册漫画收藏，而非图片收藏。
未覆盖用户真实来源、原生 ZIP 导出再导入、设备真实文件或真机。脚本已接入 Android APK verification 的独立 AVD job，尚无实际 AVD 结果；首次 CI 需核对证据及失败边界。
