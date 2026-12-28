# Venera 自用分支

这是基于 [venera-app/venera](https://github.com/venera-app/venera) 的个人自用分支，沿用 [GPL-3.0](LICENSE)。

## 社区补丁

- 为 iOS 文件导出对话框传入预期文件名。 [haukuen/venera 原始提交](https://github.com/haukuen/venera/commit/281c4f3e2c879f87ba1f37262e469778f5203946)
- 设置和同步 JSON 先写入临时文件，再替换原文件，降低写入中途退出导致配置损坏的风险。 [VeneraX 原始提交](https://github.com/Kyosee/VeneraX/commit/60161425c256fb9ac61ac1ebd3207f793b86c4ae)
- 缓存清理失败后释放清理状态，允许后续重试。 [VeneraNext 原始提交](https://github.com/CyrilPeng/Venera-Next/commit/e4afac3ec223ec3aaba4c720a36df1d7121a7c3d)

## 上游维护公告

Due to my limited time and energy, this project is no longer maintained. Feel free to fork it.

由于本人精力有限, 此项目已停止维护, 欢迎fork

# venera
[![flutter](https://img.shields.io/badge/flutter-3.41.4-blue)](https://flutter.dev/)
[![License](https://img.shields.io/github/license/venera-app/venera)](https://github.com/venera-app/venera/blob/master/LICENSE)
[![stars](https://img.shields.io/github/stars/venera-app/venera?style=flat)](https://github.com/venera-app/venera/stargazers)

[![Download](https://img.shields.io/github/v/release/venera-app/venera)](https://github.com/venera-app/venera/releases)
[![AUR Version](https://img.shields.io/aur/version/venera-bin)](https://aur.archlinux.org/packages/venera-bin)
[![F-Droid Version](https://img.shields.io/f-droid/v/com.github.wgh136.venera)](https://f-droid.org/packages/com.github.wgh136.venera/)

A comic reader that support reading local and network comics.

## Features
- Read local comics
- Use javascript to create comic sources
- Read comics from network sources
- Manage favorite comics
- Download comics
- View comments, tags, and other information of comics if the source supports
- Login to comment, rate, and other operations if the source supports

## Build from source
1. Clone the repository
2. Install flutter, see [flutter.dev](https://flutter.dev/docs/get-started/install)
3. Install rust, see [rustup.rs](https://rustup.rs/)
4. Build for your platform: e.g. `flutter build apk`

## Create a new comic source
See [Comic Source](doc/comic_source.md)

## Thanks

### Tags Translation
[EhTagTranslation](https://github.com/EhTagTranslation/Database)

The Chinese translation of the manga tags is from this project.

## Headless Mode
See [Headless Doc](doc/headless_doc.md)

