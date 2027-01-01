# 漫画原生端往返回归 C09（已接入专用CI，待首次执行）

独立脚本：`scripts/comic_reader_android_e2e.py`。
先运行 `python3 -m unittest discover -s scripts -p test_comic_reader_android_e2e.py`。
此八个 Python helper 用例已通过（含真实 CI XML 回放）（不是 Android E2E）。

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

## 首轮真实失败与校准

[run 53106868273 job 164455673153](https://github.com/Road-White/venera/actions/runs/53106868273/job/164455673153)：实际三次桌面就绪及 APK 前台稳定 30 秒均通过；进入 Favorites 后 Folders tooltip 未被旧 selector 识别，未进入 CBZ 导入或阅读。实证 artifact 18388757874（SHA256 dbdabf3445b5addc2f18c9ffa1e7475b8d916f089a62f91a69536a43b567353b、CRC 全过）。

真实 XML 中 Folders 为非 clickable 父节点，唯一同包无标签 clickable Button 子节点，父子 bounds 均 [21,406][147,532]。精确同 bounds、同包、唯一 enabled Button 才允许标签点击；实际 XML 保存在 fixtures/comic_ci_folders.xml，负向改变 bounds/包名/enable/标签/重复子节点均拒绝。仅校准 selector，不更改 AVD gate、生产 UI 或放宽其他条件；本机 Flutter 129/129、E2E helpers 22/22、readiness 10/10，待最新 CI。

## 第二轮真实阻塞与局部可访问性修复

[run 53108878781 job 164461418866](https://github.com/Road-White/venera/actions/runs/53108878781/job/164461418866) 三次新桌面就绪、稳定启动30秒、Folders实际打开成功；随后 Local 三点菜单在 Android XML 中仅暴露整个 Local clickable 行（[0,275][786,412]），没有单独 more 边界。第二份实际 artifact 18389529520 SHA c323bc292e9b37cd81cc4d7c4b76b58e27fbd2371c8675de7f12cbedbed8d4e4、CRC通过；原生CBZ/收藏/翻页未进入。保留实际 XML replay fixture comic_ci_local_merged.xml，验证旧语义不能被误判为菜单。

只对两个收藏相关控件增加可选独立 Semantics label：Local folder options（简繁中）、Import Add to favorites 的 Select a folder（既有翻译）。真实已有按钮、菜单、选中值、布局及未启用组件均保留。新增三项 Flutter widget 测试：320px/1.6×中英文真实独立 SemanticsAction.tap 打开现有菜单/选择真实合成值、保留原 Local/More/Add to favorites/当前值；未启用控件正常动作。短合成菜单名称避免 Flutter Ahem 对既有固定宽度弹菜单长文本尺寸的干扰，不声称实际原生大字长文本 popup 已验。脚本只按明确新标签操作，不依赖截图坐标。实际Flutter完整132/132，Python E2E23/23（comic helper9）及readiness10/10；新head待原生验证。

## 第三轮真实进展：原生独立收藏操作节点已验证

[run 53111042096 job 164469598479](https://github.com/Road-White/venera/actions/runs/53111042096/job/164469598479) 严格识别一次真实 Launcher ANR 后重启 AVD，三次新桌面就绪、APK 前台30s均 PASS。新生产语义实际出现独立 enabled/clickable Button Local folder options（bounds[649,296][744,391]），点击后实际 Create Folder 菜单项、New Folder 对话框均出现。随后旧测试试图匹配 Folder Name hint，但真实 EditText 文本/描述为空。Artifact 18390387967 SHA f4c2f775de0edc9b0069d5418dc94420fb8bb9db243d765751989a2d83534973、CRC通过。尚未开始导入/阅读。

只根据实际 XML 调整测试定位：精确 New Folder title、Create/Import from file/Dismiss Venera 控件，唯一同dialog父节点 enabled/focusable/clickable 非password空 EditText；tap后验focused才输入仅本轮生成名称、确认真实输入值才Create。真实 XML fixture comic_ci_new_folder.xml，负向错dialog/错包/非空/重复/焦点及危险属性 fail closed。无生产 UI 或 gate 修改。本机完整132/132、Python E2E25/25（comic11）、readiness10/10。

## 第四轮实证：真实收藏夹创建/CBZ导入，尚未通过图像渲染

[run 53113499320 job 164477329852](https://github.com/Road-White/venera/actions/runs/53113499320/job/164477329852) 真实 Launcher ANR 一次既有安全恢复（三次新桌面就绪）、APK前台30秒通过。真实UI新建 FavoriteCI386f63885882、选择该夹、系统 picker 选中 ComicCI386f63885882.cbz；Local 1册、点中同名测试书。Artifact 18391916508（SHA87370f4e03071eb709798beb27a269addbfd6c99011cd995bb16ec0903a2a1d8，ZIP CRC通过）。实际CBZ hash 09bdd0218b2da0031e0e69604369d0c3272474bf2e4db565d541065cfa9a7110 与测试推送记录一致，内部CRC和三页彩色验证全通过。实际Reader截图底部1/3、中央spinner，首次Android全屏说明遮挡；UI XML只有系统 Viewing full screen / To exit… / Got it，截图中心9点均RGB127灰，不是要求的红页，故图像验收失败。不能声称图像读取/解码成功或已证实图像故障。

另外真实App log暴露独立Reader回调异常：08:50:53.968
`type 'Null' is not a subtype of type 'String'`，
`LocalFavoritesManager.markAsRead (favorites.dart:1233)` → `onRead` → Reader init异步回调。
默认 `followUpdatesFolder=null` 传给 String existsFolder；真实本机临时SQLite回归原版2/4过、null和int两例TypeError，修复只增加合法String与现存folder检查，修后4/4。真实public onRead、有效跟更folder标记、同ID不同源/其他夹/设置值不变均覆盖。未吞其他错误，不声称它是spinner根因。

下一轮CI只允许在fresh专用AVD、实际Android唯一精确immersive三项资源ID/文本、可见同名唯一window与焦点、同窗系统日志、同Reader PID及即时重查证成立时点击一次Got it；保留前后XML/截图/窗口/日志，随后必须同PID真实Venera焦点并通过完整原页码+像素验证。实际旧XML已回放；window dump格式因旧artifact未保存当时dump，仅有合成正/负向模拟+真实日志，现场证据不足会安全失败。不改全局设置、不重复确认。额外只读核对fresh ROOT唯一测试册的3个原PNG及原copy cover bytes，正常release sandbox拒绝则记录NOT RUN（不放宽UI门槛）。

本机完整Flutter136/136、mark-read变更分析无问题、Python E2E31/31（comic17）、readiness10/10，真实新head AVD待验证。

### Fifth native run and next diagnostic

Exact PR head `2783ca735ca64b2b23d2d3a6138bdb79550a0be4`, Android run
[53116456554](https://github.com/Road-White/venera/actions/runs/53116456554),
comic job 164485667829: **FAILED**. Artifact 18392812460 SHA-256
`845538ec3f9ec720fa96ce450094acec49b2ee76478b04ccef368050bd19ec1b`.
The synthetic archive and all three managed PNGs plus the copied original
cover were byte-for-byte verified. The exact first-use OS fullscreen
confirmation was acknowledged once; the same Venera PID then owned the
focused window. Reader XML reported 1/3, but all nine center screenshot
samples were white (255,255,255), instead of the known red (230,30,35),
with a visible spinner. The earlier favorites null-setting TypeError did not
recur. Actual frame delivery is not established, and later E2E steps are
not yet verified. The independent PR30 native filesystem classification fix
was tested A/B on Mac with real local PNG loading and PhotoView pixels:
both versions rendered the same red pixels, despite only the new version
classifying the file correctly. No shared Android root cause is proven.

For the next disposable test APK only, enable
`VENERA_COMIC_CI_DIAGNOSTICS=true` at build time. Ordinary builds leave
the compile-time option false. With the option enabled, only the exact
app-owned Android managed directory, generated title ComicCI plus twelve
lowercase hexadecimal digits, and numbered PNG 1–3 are eligible. Logcat
contains fixed page number and phase only, never path, URL, bytes, or
source/comic IDs. The codec forwards the original frame metadata, frame
requests, and disposal without extra frame requests or image listeners.
A `chunk-listener-end` event can occur normally after stream closure and is
not itself evidence of failed image loading. These traces distinguish the
provider, file check/read, buffer, codec, and frame stages; they do not change
or replace the Android page number and pixel acceptance gate. Local Flutter
tests use the original synthetic PNG in a temporary directory through a
scoped test IO override; both enabled and disabled builds must render the
real RGB frame and wrong-directory input must emit no trace. The new native
diagnostic is NOT RUN until exact-head hosted Android execution.

### Sixth run: decoded frame retained, display regression reproduced

PR #29 exact head `eee9041094ca7b3b2fc2bae5fe5329f5a5923826`,
[Android run 53122392657](https://github.com/Road-White/venera/actions/runs/53122392657),
comic job 164504353389, evidence 18395413688 (SHA-256
`460dd7d0337d1ae60b9df5007686ef3b93c7ba80ce8673843d37bac57428a4ac`).
The original managed bytes matched. The actual page-one image was red
with 1/3 and the actual second image was green with 2/3. The synthetic
favorite survived a process restart (PID 3657 -> 5421). The reopened reader
reported 2/3, but its screen still showed the spinner and none of the three
strict image color gates passed. The original images and Flutter provider,
buffer, codec and frame stages all completed in both processes, including
page-two frame-done at 10:14:26.261 in PID 5421; this does not establish that
PhotoView displayed that frame. No common root cause with PR30 is proven.

The pinned PhotoView wrapper resets its loading flag on
`didChangeDependencies` even when resolving the same stream key, then
returns without replacing the listener. The original reader's loading
builder read inherited MediaQuery and theme on that wrapper's context.
The exact old loading builder, extracted unchanged, reproduced this with
real synthetic page-two PNG in a host Flutter test (initial 2/3 green
31,211,45; inherited viewport change -> persistent spinner and non-green
254,247,255; final regression 2/3 passed, one failed). Moving that builder's
unchanged UI into its own StatelessWidget isolates inherited dependencies
and preserves the frame: the same test now stays green across viewport,
theme and text-scale changes at 320x640. A real first-page drag to second
page with adjacent precache verifies the red and green pixels, and
determinate/indeterminate progress and original error-retry interaction
are checked. The existing NetworkError is already a child widget;
its callback and visual behavior remain unchanged. The native triggering
event is not established; the final cold restart 2/3 green gate is
mandatory and must pass on a fresh actual Android emulator before claiming
resolution. No changes to the pinned PhotoView package, SDK, cache policy,
or reader image request path.
