<p align="center"><img src="snapshots/app-icon-rounded.png" width="112" height="112" alt="ClickAPK 绿色机器人图标"></p>
<h1 align="center">ClickAPK</h1>
<p align="center">在访达和资源管理器中预览 APK，并把应用安装到 Android™ 手机或模拟器。</p>
<p align="center"><a href="README.md">English</a> · <strong>简体中文</strong></p>
<p align="center">
  <img src="snapshots/macos.svg" alt="macOS 13+">
  <a href="LICENSE"><img src="snapshots/license.svg" alt="GPL-3.0 许可证"></a>
  <a href="https://t.me/clickapk_chat"><img src="snapshots/telegram.svg" alt="加入 ClickAPK Telegram 交流群"></a>
  <a href="https://linux.do/"><img src="snapshots/linux-do.svg" alt="访问 LINUX DO 社区"></a>
</p>
<p align="center">
  <a href="#功能简介">功能简介</a> ·
  <a href="#apk-预览">APK 预览</a> ·
  <a href="#下载">下载</a> ·
  <a href="#快速上手">快速上手</a> ·
  <a href="macos/README.md">macOS 源码</a> ·
  <a href="windows/README.md">Windows 源码</a>
</p>

<p align="center">
  <img src="snapshots/overview-zh.svg" width="760" alt="ClickAPK 在访达中选中 APK 并显示包名、版本和 SDK 信息">
</p>
<p align="center"><sub>在访达中选中 APK，查看安装包信息。</sub></p>
<p align="center">
  <img src="snapshots/install-success-zh.png" width="760" alt="ClickAPK 显示安装成功，并提供启动应用、查看日志和切换设备的操作">
</p>
<p align="center"><sub>完成安装后，在同一窗口管理设备和应用。</sub></p>

## 功能简介

ClickAPK 是一款桌面端 Android 安装包查看与安装工具。它把安装包信息和设备安装放在同一个流程里，适合开发测试、日常装机和管理多个 Android 设备。

- **先预览安装包。** 选中 `.apk`、`.apks` 或 `.xapk` 后即可查看应用图标、包名、版本号和 SDK 信息。
- **连接后直接安装。** 通过 USB 或无线调试，把可信的安装包安装到 Android 手机或模拟器，也支持多台设备同时安装。
- **融入文件管理器。** macOS 支持访达「快速查看」，Windows 支持资源管理器预览窗格和文件关联。
- **内置 ADB。** 发布包下载后即可使用，无需额外配置就能预览或安装。

## APK 预览

下面是 ClickAPK 对常见安装包格式的预览效果。预览只读取本机文件，不会启动安装，也不需要连接手机。

<table>
  <tr>
    <td align="center"><img src="snapshots/quick-look-zh.png" width="250" alt="ClickAPK 预览 APK，显示包名、版本和 Android SDK 信息"><br><sub>APK · 单个安装包</sub></td>
    <td align="center"><img src="snapshots/quick-look-apks-zh.png" width="250" alt="ClickAPK 预览 APKS 分包安装包，显示包名、版本和 SDK 信息"><br><sub>APKS · 分包安装包</sub></td>
    <td align="center"><img src="snapshots/quick-look-xapk-zh.png" width="250" alt="ClickAPK 预览 XAPK 安装包，显示包名、版本和 SDK 信息"><br><sub>XAPK · 打包安装包</sub></td>
  </tr>
</table>

<p align="center">
  <img src="snapshots/main-window-zh.png" width="540" alt="ClickAPK 主窗口，可拖入 APK、APKS 或 XAPK 安装包并安装到 Android 设备">
</p>
<p align="center"><em>将安装包拖入 ClickAPK，即可安装到已连接的 Android 手机或模拟器。</em></p>
## 下载

[ClickAPK v1.3.0](https://github.com/clearway-apps/ClickAPK/releases/tag/v1.3.0) 支持 macOS 13 及以上版本，以及 Windows 10 22H2 和 Windows 11 x64。使用旧版的用户请手动安装本版，后续版本可在应用内更新。

| 平台 | 下载 |
| --- | --- |
| macOS · Apple 芯片（M 系列） | [ARM64 磁盘映像](https://github.com/clearway-apps/ClickAPK/releases/download/v1.3.0/ClickAPK-1.3.0-macos-arm64.dmg) |
| macOS · Intel | [Intel 磁盘映像](https://github.com/clearway-apps/ClickAPK/releases/download/v1.3.0/ClickAPK-1.3.0-macos-x86_64.dmg) |
| Windows x64 | [安装版](https://github.com/clearway-apps/ClickAPK/releases/download/v1.3.0/ClickAPK-1.3.0-windows-x64-setup.exe) · [便携版](https://github.com/clearway-apps/ClickAPK/releases/download/v1.3.0/ClickAPK-1.3.0-windows-x64-portable.zip) |

[SHA256SUMS 校验文件](https://github.com/clearway-apps/ClickAPK/releases/download/v1.3.0/SHA256SUMS) 包含以上四个文件的校验值。在「苹果菜单 → 关于本机」查看 Mac 的芯片或处理器。

**校验下载文件。** 在终端输入 `shasum -a 256`，加一个空格，再把 DMG 拖入终端并按回车。将结果与 `SHA256SUMS` 中对应文件的校验值比对。若不一致，请丢弃该 DMG。

**首次打开**时，macOS 可能拦截应用。当前构建使用临时签名（ad hoc），未经 Apple 公证。请核实来源，阅读 [Apple 的安全指南](https://support.apple.com/zh-cn/102445) 后再决定是否打开，并保持系统安全保护开启。

**从 Mac 旧版 ClickAndroid 升级**时，请先退出旧应用。ClickAPK 首次启动会导入旧版安装设置，沿用原有安装历史。如使用过默认打开方式，请在「设置 → 系统文件关联」中重新选择 ClickAPK。

**Windows x64** 的安装版支持资源管理器预览。便携版请完整解压后运行。两种版本均未签名，Windows 可能提示发布者未知。请按 [Windows 使用说明](windows/README.md) 校验下载文件并保持系统安全保护开启。

## 快速上手

macOS 和 Windows 版默认跟随系统语言。中文系统显示简体中文，其他系统显示英文。可在 Mac 的「设置 → 语言」或 Windows 的「设置 → 界面语言」中手动切换。重新打开访达的「快速查看」或 Windows 资源管理器的预览窗格即可查看切换效果。Windows 便携版单独保存语言设置。

1. **打开 ClickAPK**。如果使用 DMG，将 ClickAPK 拖入「应用程序」，推出磁盘映像，再从「应用程序」启动。
2. **预览安装包**。在访达选中 `.apk`、`.apks` 或 `.xapk` 文件，按**空格键**查看包名、版本、图标和可用的 SDK 信息。快速查看只读取本机文件，无需连接手机，不调用 ADB，也不会触发安装。若只看到通用图标，可检查[系统设置中的「快速查看」扩展](https://support.apple.com/zh-cn/guide/mac-help/mtusr003/mac)。
3. **连接手机**。在 Android「开发者选项」中开启 USB 调试，用数据线连接并解锁手机，只给可信的电脑授权。Android 11 及以上手机也可使用[无线调试](https://developer.android.com/tools/adb?hl=zh-cn#wireless-android11)。将手机和 Mac 连到同一 Wi-Fi，点「无线」，先用配对码配对，再用手机无线调试主界面显示的端口连接。
4. **安装来源可信的应用**。仅一台设备就绪时，用 ClickAPK 打开文件就会立即安装。可以把文件拖入 ClickAPK、按 **⌘O** 选包，或在访达选择「打开方式 → ClickAPK」。想直接双击安装，可以在「设置 → 系统文件关联」中将 ClickAPK 设为默认打开程序。

| 已就绪设备 | 打开安装包后 |
| --- | --- |
| 一台 | 直接安装到这台设备。模拟器也算一台设备。 |
| 多台 | 核对勾选的目标并确认，可以同时安装到多台设备。 |
| 没有 | 持续检测连接。若随后有一台设备就绪，可能自动开始安装。 |

**批量安装时**，ClickAPK 会记住原先选定的设备。如果目标设备断开，只剩其他设备在线，下一包会等你重新选择并确认。点「取消全选」后，自动刷新也会保留空选状态。

安装成功后，可点「启动应用」或查看手机上的应用详情。这两项操作只针对安装时的设备和 Android 用户。换了手机后，请重新连接原手机再试。安装历史保存在 Mac 本机。如需从历史记录重装，请保留原始文件。

### 安装包与常见问题

- **分包和批量安装**。同时选择基础 APK 和匹配的分包。同包名的散装 APK 会合并安装，不同应用排队处理。macOS 版会安装 APKS、XAPK 中的 APK 文件，请选择适配目标设备的包。macOS 版不会复制 OBB 扩展资源。
- **ADB**。发布包内置 Android 调试桥。在「设置 → ADB 工具配置」可查看实际路径、指定本机可执行文件，或优先使用内置副本。找不到设备时，检查数据线和手机上的授权提示。
- **安装冲突**。签名不一致或版本降级时，Android 可能拒绝覆盖安装。若出现卸载重装提示，请先核对目标设备、Android 用户和包名。**卸载可能永久删除该用户的应用数据。** 需要保留数据时请选择取消。卸载后也可能重装失败。
- **ClickAPK 自身更新**。带更新器的版本每次启动会检查一次 GitHub。macOS 自动下载对应架构的稳定版 DMG，Windows 从同一正式版自动下载对应的安装包或便携包。SHA-256 校验通过后，主窗口在前台且没有待处理任务时会弹出提示。点「运行更新」才会替换并重启，点「稍后」可继续使用。手动检查入口在 macOS「设置 → 应用更新」和 Windows 顶部工具栏。

## 交流与反馈

使用中遇到问题，欢迎加入 [ClickAPK 用户交流群](https://t.me/clickapk_chat)，中文、英文都可以。想收到新版本公告和测试邀请，可以关注 [Clearway 官方频道](https://t.me/clearway_apps)。

可复现的问题和功能建议请[提交 GitHub Issue](https://github.com/clearway-apps/ClickAPK/issues/new/choose)。发截图前请遮住设备序列号、配对码和个人文件路径，请勿上传未公开的安装包。

## 从源码构建

在 Mac 上准备好 Xcode 命令行工具、macOS SDK 和 Swift 5.9 或更高版本，在仓库根目录运行以下命令。

```sh
swift run --package-path macos ClickAPKTestRunner
./macos/scripts/build_app.sh --output-dir dist/local
```

使用 `--output-dir` 时，默认采用临时签名（`CLICKAPK_SIGNING_MODE=adhoc`）。构建结果为 `dist/local/ClickAPK.app`，包含两个快速查看扩展，保留「应用程序」中已安装的副本。首次构建会下载并校验 [adb.lock](macos/scripts/adb.lock) 指定版本的 Platform-Tools。

如需离线构建并保留内置 ADB，请准备相同版本的 macOS Platform-Tools 原始 ZIP，将下方路径替换为本地路径。

```sh
CLICKAPK_ADB_ARCHIVE="/path/to/platform-tools_r37.0.3-darwin.zip" \
  ./macos/scripts/build_app.sh --output-dir dist/local
```

本地构建也可加 `--no-bundle-adb` 省略内置副本，安装 Android 应用前再选择本机 ADB。正式发布的 DMG 需要内置 ADB。

**本地验证请保留 `--output-dir`。** 不带参数运行 `build_app.sh` 或显式使用 `--install`，默认会进入自签名安装流程。成功后会替换 `/Applications/ClickAPK.app`，注册扩展，并将匹配的旧应用副本移到废纸篓。

```sh
# 按当前 Mac 的架构打包
./macos/scripts/package_dmg.sh --output-dir dist/release

# 指定打包 Intel 版本
./macos/scripts/package_dmg.sh --arch x86_64 --output-dir dist/release
```

两个脚本都支持 `--arch arm64` 和 `--arch x86_64`。双架构离线演练和正式发布步骤见[维护者发布指南](docs/RELEASING.md)。

## 仓库结构

| 位置 | 内容 |
| --- | --- |
| [macos/](macos/README.md) | Swift 工程、访达扩展、测试和 Mac 构建脚本。 |
| [windows/](windows/README.md) | 独立的 Windows 工程、资源管理器扩展、测试和打包工具。 |
| [scripts/](scripts/) · [工作流](.github/workflows/) | Python 发布检查脚本和两个平台的 GitHub Actions 工作流。 |
| `dist/` | Mac 应用位于 `dist/local/`，DMG 位于 `dist/release/`，Windows 产物位于 `dist/windows/`。 |

[更新记录](CHANGELOG.md) · [参与贡献](CONTRIBUTING.md) · [第三方声明](THIRD_PARTY_NOTICES.md)

© 2026 Clearway · [GNU 通用公共许可证第 3 版](LICENSE)

Android is a trademark of Google LLC. ClickAPK 是独立项目。
