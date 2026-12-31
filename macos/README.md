# ClickAPK for macOS

[English overview](../README.md) · [简体中文使用指南](../README_zh_CN.md#快速上手) · [Windows 工程](../windows/README.md)

macOS 版使用 SwiftUI，支持 macOS 13 及以上版本。构建需要 Xcode 命令行工具、macOS SDK 和 Swift 5.9 或更高版本。请保留上层仓库的 [LICENSE](../LICENSE) 和 [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md)，打包时会将它们复制到应用的 `Contents/Resources/licenses/`。

在「设置 → 语言」中可选择「跟随系统」、简体中文或 English。访达的「快速查看」扩展只读取独立的语言偏好，重新预览文件时使用新语言。若 APK 提供对应语言的应用名称，预览会优先显示该名称。ADB 的原始输出保留原文。

## 应用更新

每次启动会检查一次 GitHub 最新稳定版。应用在后台下载与当前构建架构匹配的 DMG，并对照同一版本的 `SHA256SUMS` 校验。可在「设置 → 应用更新」中手动重试或取消下载。

主窗口在前台且没有待处理任务时，选「运行更新」开始替换，或选「稍后」继续工作。独立更新器只读挂载 DMG，复核应用、扩展和版本，准备好后才让主程序退出。在原目录交换两份应用，收到新版启动确认后清理备份。请先把 ClickAPK 拖入可写的应用程序目录。若系统阻止启动，请保留系统安全设置并查看错误提示。

## 测试与本地构建

以下命令都在 `macos/` 目录运行。从仓库根目录开始时，先执行 `cd macos`。测试会读取两端共用的 [APK、APKS 和 XAPK 样例](../windows/tests/Packages/Fixtures/)，请保留仓库目录结构。运行这些测试无需安装 Windows 工具链或连接手机。

```sh
swift run ClickAPKTestRunner
./scripts/test_updater.sh
./scripts/build_app.sh --output-dir ../dist/local
```

第一条命令运行核心测试。第二条命令用临时 DMG 测试更新器、取消和回滚。第三条命令在仓库根目录的 `dist/local/` 生成 `ClickAPK.app`，包含访达预览与缩略图扩展。再次构建会替换该输出目录里的应用副本。此模式保留「应用程序」中已安装的版本，也不会主动注册扩展。

**验证构建时请保留 `--output-dir`。** 不带参数运行 `build_app.sh` 或使用 `--install` 会进入安装流程。安装成功后，脚本会替换 `/Applications/ClickAPK.app`、注册扩展，并将匹配的旧应用副本移到废纸篓。

## 构建缓存与 ADB

- Swift 包的构建缓存默认位于 `macos/.build/`。应用打包脚本可用 `CLICKAPK_SCRATCH_PATH` 指定另一处 Swift 构建目录。
- 首次打包默认下载 [adb.lock](scripts/adb.lock) 指定的 macOS Platform-Tools 原始 ZIP，缓存在 `macos/.deps/`。可用 `CLICKAPK_CACHE_DIR` 指定其他缓存目录。构建脚本会核对压缩包、ADB 和声明文件的 SHA-256 值，并检查 ADB 的架构和签名。
- 如需离线打包并内置 ADB，请将下方路径替换为对应版本原始 ZIP 的绝对路径。若校验不通过，应检查版本和文件来源。

```sh
CLICKAPK_ADB_ARCHIVE="/path/to/platform-tools_r37.0.3-darwin.zip" \
  ./scripts/build_app.sh --output-dir ../dist/local
```

仅调试界面或访达预览时，可给应用构建命令加 `--no-bundle-adb`。此时安装 Android 应用需要本机另有可用的 ADB。正式 DMG 要求内置 ADB。

## 签名与打包

指定 `--output-dir` 时默认使用 `CLICKAPK_SIGNING_MODE=adhoc`，无需开发者证书。安装模式默认使用本机自签名身份。其他签名模式见 [signing.sh](scripts/signing.sh)。请勿提交签名私钥、证书备份或密码。

```sh
# 按当前 Mac 架构生成 DMG
./scripts/package_dmg.sh --output-dir ../dist/release

# 显式指定 Intel 版本
./scripts/package_dmg.sh --arch x86_64 --output-dir ../dist/release
```

两个脚本都支持 `--arch arm64` 或 `--arch x86_64`。指定 `--output-dir` 时，路径相对于当前工作目录解析。`package_dmg.sh` 省略该参数时始终输出到仓库根目录的 `dist/release/`。脚本会验证生成的磁盘映像、主应用、两个扩展、内置 ADB 和声明文件。

临时签名构建未经 Apple 公证，macOS 可能拦截首次启动。请参考 [Apple 安全指南](https://support.apple.com/zh-cn/102445)，保持系统安全保护开启。对外发布前，按[发布指南](../docs/RELEASING.md)在对应架构的 Mac 上验证实际 DMG、访达预览、缩略图以及授权测试机的安装流程。

## 从 ClickAndroid 迁移

主应用标识恢复为 `com.clickapk.installer`，两个快速查看扩展随主应用更新。首次启动会从 `com.clickandroid.installer` 读取安装偏好。若电脑上还保留更早的 ClickAPK 配置，迁移时以 ClickAndroid 中已有的同名设置为准。之后的改动只写入 ClickAPK。两个版本共用 `Application Support/ClickAPK/history.json`，请先退出旧版，避免同时写入。通过 DMG 拖入应用时，旧名称的应用不会自动被替换。

构建脚本优先读取 `CLICKAPK_*` 环境变量，并兼容旧的 `CLICKANDROID_*` 变量。新配置请使用上面的 ClickAPK 示例。

## 双架构离线演练

在仓库根目录运行 `python3 -B scripts/rehearse_macos.py --check-source` 检查待公开文件。准备好上文指定的 Platform-Tools 原始 ZIP 后，在根目录运行 `python3 -B scripts/rehearse_macos.py`。脚本会从同一份源码副本运行测试、打包并挂载验证两份 DMG。整个过程无需访问 GitHub，保留已安装的应用。

每次成功演练都会在 `dist/rehearsals/` 下新增一个目录。`candidate/` 中包含两份 DMG 和 `SHA256SUMS`，同级保存源码 ZIP、源码校验值和构建记录。交叉编译的版本仍需在对应芯片的 Mac 上完成[实机验收](../docs/MACOS_ACCEPTANCE.md)。

## 工程入口

| 路径 | 内容 |
| --- | --- |
| [Package.swift](Package.swift) | Swift 包和测试程序定义 |
| [Sources/ClickAPK](Sources/ClickAPK/) | 主应用、设备选择与安装流程 |
| [Sources/ClickAPKUpdater](Sources/ClickAPKUpdater/) | 校验、挂载、替换、重启和失败回滚 |
| [Sources/ClickAPKCore](Sources/ClickAPKCore/) | 安装包解析、ADB、安装历史与更新检查 |
| [APKPreviewExtension](Sources/APKPreviewExtension/) · [APKThumbnailExtension](Sources/APKThumbnailExtension/) | 访达快速查看与缩略图 |
| [Resources/](Resources/) | 应用图标、版本、文件关联和扩展权限 |
| [Tests/](Tests/) · [scripts/](scripts/) | 核心测试与 macOS 构建工具 |

© 2026 Clearway · [GPL-3.0](../LICENSE) · [参与贡献](../CONTRIBUTING.md)
