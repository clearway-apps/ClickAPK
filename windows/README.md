# ClickAPK for Windows

[English overview](../README.md) · [简体中文概览](../README_zh_CN.md) · [Telegram 交流群](https://t.me/clickapk_chat)

本目录提供独立的 Windows 源码，目标系统为 Windows 10 22H2 和 Windows 11 x64。桌面和 Android 真机验收步骤见[验收说明](tests/验收说明.txt)。

在「设置 → 界面语言」中可选择「跟随系统」、简体中文或 English。安装版将语言选项同步给资源管理器预览，新打开的预览会采用该选项。便携版将语言保存在自己的配置中，不更改资源管理器。

## 应用更新

每次启动检查一次 GitHub 上的 `vX.Y.Z` 正式版，也可在顶部工具栏点击「检查更新」。安装版只下载对应的安装器，便携版只下载 ZIP。程序对照同一版本的 `SHA256SUMS` 校验下载内容。检查失败时可手动重试。

主窗口回到前台且安装队列空闲时会提示「运行更新」或「稍后」。点击「运行更新」会退出 ClickAPK，由独立更新器完成替换后重新打开。安装版保留原安装位置和扩展，便携版只替换解压目录中由程序管理的文件。请保留 `ClickAPK.Updater.exe` 和 `ClickAPK.files`。更新失败时会尝试恢复原版本，设置和历史记录保存在用户目录中。

## 下载与校验

[ClickAPK v1.3.0](https://github.com/clearway-apps/ClickAPK/releases/tag/v1.3.0) 与 macOS 共用一个标签。需要资源管理器集成时下载[安装版](https://github.com/clearway-apps/ClickAPK/releases/download/v1.3.0/ClickAPK-1.3.0-windows-x64-setup.exe)。也可下载[便携版](https://github.com/clearway-apps/ClickAPK/releases/download/v1.3.0/ClickAPK-1.3.0-windows-x64-portable.zip)，完整解压后运行 `ClickAPK.exe`。从 v1.0.0-windows 升级时需手动安装一次。

**Windows 版本未签名。** Windows 可能提示发布者未知或显示 SmartScreen 警告。请确认下载来源，保持系统安全保护开启。在下载目录打开 PowerShell，执行以下命令，将下载文件的哈希值与同一版本的 [`SHA256SUMS`](https://github.com/clearway-apps/ClickAPK/releases/download/v1.3.0/SHA256SUMS) 中对应文件名的值比对。校验值不一致时请勿运行。

```powershell
Get-FileHash -Algorithm SHA256 .\ClickAPK-*-windows-x64-* | Format-List
```

## 本地构建产物

完整打包后，成品保存在仓库根目录的 `dist/windows/`（从本目录访问 `../dist/windows/`）。该目录不随源码分发。

| 文件 | 用途 |
|---|---|
| `ClickAPK-Setup-x64.exe` | 为当前用户安装，可选择安装目录，注册文件关联候选、图标、缩略图、只读预览和 APK 悬停提示。 |
| `ClickAPK-Portable-x64.zip` | 完整解压后运行 `ClickAPK.exe`，无需注册资源管理器扩展。 |
| `ClickAPK-Windows-Tests.zip` | 本地验收包，含三个测试安装包、原生扩展测试程序、PowerShell 脚本及说明。 |
| `SHA256SUMS.txt` | 核对上述三个文件的 SHA-256 校验值。 |

维护者请参阅 [Windows 发布流程](../docs/RELEASING.md#windows)。公开分发前请在两套目标系统完成兼容性测试，并复核第三方组件的分发条件。GitHub 正式版提供两个 Windows 包、两份 macOS 磁盘映像和统一的 `SHA256SUMS`。验收工具包仅供本地测试。

## 开发者使用流程

安装版在欢迎页之后可选择安装位置，默认使用 `%LOCALAPPDATA%\Programs\ClickAPK`。升级时会显示上次的目录，也可以改选其他可写文件夹。更换安装位置会保留设置和安装历史。

安装后，在资源管理器中将鼠标停在本地 `.apk` 文件上，可查看包名、版本名和版本代码。悬停不会安装应用或连接手机。提示跟随 ClickAPK 的界面语言。便携版不注册此功能。

如果 APK 图标或悬停提示没有刷新，可在安装完成页勾选「重启资源管理器以刷新 APK 图标」。此项默认关闭，与启动 ClickAPK 的选项相互独立。请先完成文件复制或移动，重启时桌面和任务栏会短暂消失。

旧版 ClickAndroid 安装版与 ClickAPK 共用资源管理器扩展标识。升级时先退出并卸载旧版，再安装 ClickAPK，按需重新选择默认应用。安装版和便携版会分别读取对应旧版的设置与安装历史。新版本只写入自己的目录，已有 ClickAPK 配置优先。

1. 连接授权测试机，或通过「无线连接与配对」配对。ADB 按手动指定、本机 SDK、PATH、内置副本的顺序查找。实际路径见窗口底栏。点击设置可选择其他 adb.exe。
2. 按 Ctrl + O 选包或拖放。安装版可在 Windows 默认应用中分别关联 APK、APKS、XAPK。唯一目标已在线时直接安装，多台可用时选择设备，图钉只在本次运行期间有效。
3. 单台设备按顺序安装，设备之间可以并行。取消排队任务不会影响正在安装的任务。只有等待过设备的任务需要重新确认连接。已固定真机断开时，模拟器不会自动接手。
4. XAPK 内的主资源和补丁文件随 APK 自动部署。传输中断后可以单独重试资源。不要在手机报告资源未就绪时把任务当成成功。卸载有丢失本地数据的风险，每台设备单独确认，默认取消。
5. 点击 × 时，有未完成任务就最小化到任务栏。任务结束后再次关闭，有固定设备就留在系统托盘，否则退出。安装版和便携版分别保存本机设置与最近 100 条历史记录，位于 `%LOCALAPPDATA%\ClickAPK`。

## 构建与测试

在本目录运行。已验证的 macOS 构建工具组合为 .NET SDK 8.0.428、Python 3.9、llvm-mingw 20261215、NSIS 3.13。Windows 使用含 MSVC v143、Windows SDK 和 MSBuild 的 x64 Developer PowerShell。两个环境都需要 .NET 8 SDK、Python 3.9 以上和 NSIS。主程序使用 .NET Framework 4.8，.NET 8 用于构建和跨平台测试。

```sh
python3 build/package.py --test-only
python3 build/package.py
python3 packaging/verify-dist.py --require-unsigned --sevenzip /path/to/7zz
```

使用 `--test-only` 只构建和测试，不生成发行包。`bin/`、`obj/` 和依赖缓存保留在 Windows 工程内。`verify-dist.py` 默认读取仓库根目录的 `dist/windows/`。`--require-unsigned` 检查 ClickAPK 自有的 9 个程序和库是否都没有嵌入签名，保留第三方文件的原始签名。

Windows 上可以用 python 替代 python3。首次恢复依赖需要访问 NuGet。完整打包脚本默认下载固定版本的 Google Windows Platform-Tools 并核实 SHA-256，也可通过 `--platform-tools <本地压缩包>` 传入同一份原始 ZIP。编译器和 NSIS 未加入 PATH 时，设置 CXX、MAKENSIS 和 NSISDIR，参见[打包与资源管理器扩展说明](packaging/README.md)。

| 模块 | 职责 |
|---|---|
| src/Desktop | C# WPF，文件入口与单实例转交、窗口、托盘、设备选择、设置和历史。 |
| src/Updater | 在主程序退出后升级安装版或便携版，验证重启结果并处理回滚。 |
| src/Core | 安装快照、目标选择、队列状态、传输与冲突流程。 |
| src/Adb | 启动本机客户端、配对、设备规格、安装、卸载复核、OBB 传输与校验。 |
| src/Packages | 二进制清单、资源表与图标、分包选择和安全提取。 |
| src/Inspect | 只读预览进程，不引用 ADB。 |
| src/Shell | 原生 x64 COM 扩展。通过打包脚本单独编译，避免在 macOS 上加载 Visual Studio C++ 项目。 |

## 验收范围

- 离线检查覆盖队列、模拟 ADB、安装流程、APK/APKS/XAPK 样例、预览进程输出，以及两份发行包的内容和注册配置。使用真实 bundletool 分包与测试签名 APK，设备命令用模拟程序验证。
- 按[验收说明](tests/验收说明.txt)准备本地测试文件。先测试便携版启动与关闭。在专用干净账户上才能执行安装、升级、卸载测试。最后使用测试手机验证 USB、无线调试、签名冲突、断线恢复与 OBB 离线启动。
- 常用的 SDK、CPU 架构、语言与密度分包已覆盖。部分设备组、纹理压缩格式或其他特殊条件会提示不支持。复杂矢量图标可能回退到通用图标。详见[测试样例和基准](tests/Packages/README.md)。
- Windows 安全策略、文件来源标记和资源管理器缓存可能影响预览。目标手机需要允许 ADB 访问对应的 OBB 目录，依赖厂商 USB 驱动的电脑也需具备合适的驱动。软件不会自动安装驱动或绕过设备授权。
- Platform-Tools 37.0.3 的来源、校验值、ADB 原始声明和配套组件信息随发行包保留。参见[第三方组件清单](build/notices/Components.txt)。

## 许可

© 2026 Clearway · [GPL-3.0](../LICENSE) · [第三方声明](../THIRD_PARTY_NOTICES.md)
