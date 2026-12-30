# Venera 自用版

Venera 是一款漫画和文字小说阅读器。这个个人维护分支以 iPhone 为主要测试平台，也提供 Android 测试构建。下列功能以本仓库的 `master` 分支为准，可下载的 iOS 版本以 Releases 为准。 [查看自用版 Releases](https://github.com/Road-White/venera/releases)

## 漫画

- **本地书库**支持从图片目录和归档导入漫画，也能恢复本地下载。可以按漫画或章节整理库内内容，并按需保留原始文件、收藏和阅读历史。
- **在线阅读**支持通过 JavaScript 漫画源浏览、搜索和下载章节。支持收藏、追更和阅读历史，章节加载失败或超时可以在阅读器内重试。 [漫画源开发说明](doc/comic_source.md)
- **离线下载**会核对所选章节的图片列表，避免把中断或不完整的下载计划当作可用内容。

## 小说

- **本地阅读**支持导入不超过 5 MiB 的 UTF-8 TXT。同一正文会自动去重，可以按书名查找、收藏、调整字号、搜索已加载的正文并继续上次的阅读进度。
- **OPDS 2** 支持预览书名和作者，在来源提供兼容搜索接口时可以搜索目录。符合条件的开放授权 TXT 可单独确认后导入书架。
- **在线章节**支持通过 `chapter-json` 来源浏览书目和目录，按章读取 UTF-8 正文，并保存上次阅读的章节和页码。
- **来源管理**支持从本地 JSON 或公开 HTTPS 链接导入配置，可合并或替换现有来源。预览、在线搜索和读取正文需要用户确认。 [小说功能说明](docs/novel-reader.md) · [来源示例](examples/novel-source)

## iPhone 安装与测试

从 Releases 下载 `.ipa`，在 **AltStore Classic → My Apps → ＋** 导入并用自己的 Apple 账户签名。也可以在 AltStore Classic 中添加 Release 同时提供的 `altstore-source.json` 来源。 [下载 IPA](https://github.com/Road-White/venera/releases/latest) · [AltStore 来源链接](https://github.com/Road-White/venera/releases/latest/download/altstore-source.json)

在 Mac 上可以用 Xcode 构建模拟器版，通过 Device Hub 在虚拟 iPhone 上操作。当前主线支持 iOS 27 的场景生命周期。GitHub Actions 提供 iPhone 模拟器冷启动检查、截图和日志，也归档测试用的 iPhone IPA 和 Android APK。 [iOS 验证](https://github.com/Road-White/venera/actions/workflows/mobile-verification.yml) · [Android 验证](https://github.com/Road-White/venera/actions/workflows/android-verification.yml)

## 上游与许可证

本项目基于 venera-app/venera，保留上游及社区贡献者的署名，采用 GPL-3.0 许可证。 [上游仓库](https://github.com/venera-app/venera) · [许可证](LICENSE)
