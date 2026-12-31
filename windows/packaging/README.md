# ClickAPK 的 Windows 安装包与资源管理器扩展

完整构建入口是 [build/package.py](../build/package.py)。在 `windows/` 目录运行以下命令，脚本会运行测试、组装便携目录，再从同一份文件生成 ZIP 和 EXE。所有成品写入仓库根目录的 `dist/windows/`。

```powershell
python build/package.py
```

## 构建环境

Windows 构建机使用 x64 Developer PowerShell、VS 2022 的 MSBuild、MSVC C++ 桌面工作负载、Windows 10 或 11 SDK、项目要求的 .NET SDK、Python 3.9 以上及 NSIS 3。推荐使用 NSIS 3.13。可以用 `-MSBuild` 和 `-MakeNSIS` 指定可执行文件。

如果已有干净的应用目录，以下命令可单独构建安装包。目录内应包含主程序、`ClickAPK.Updater.exe`、由打包脚本生成的 `ClickAPK.files`、`ClickAPK.Inspect.exe`、`ClickAPK.ico`、ADB、原生和托管依赖、声明文件。请将输出放在该目录以外。

```powershell
.\packaging\build-installer.ps1 -Stage .\stage\ClickAPK -Output ..\dist\windows\ClickAPK-Setup-x64.exe -Version 1.3.0
```

在 macOS 或 Linux 上，指定 llvm-mingw 的 x64 工具链和 NSIS 路径即可交叉构建。NSIS 的 `share/nsis` 必须包含 Unicode 安装程序资源及 System 插件。

```bash
export CXX=/path/to/llvm-mingw/bin/x86_64-w64-mingw32-clang++
export MAKENSIS=/path/to/nsis/bin/makensis
export NSISDIR=/path/to/nsis/share/nsis
bash packaging/build-installer.sh stage/ClickAPK ../dist/windows/ClickAPK-Setup-x64.exe 1.3.0
```

只编译原生 DLL 可使用 `bash src/Shell/build-cross.sh src/Shell/bin/Release`。原生 Windows 构建使用 `msbuild src/Shell/ClickAPK.Shell.vcxproj /p:Configuration=Release /p:Platform=x64`。NSIS 的启动程序为 x86 Unicode，安装前检查系统为原生 Windows x64。主程序、只读检查程序和 COM 扩展都是 x64。

## 安装与移除

从旧版 ClickAndroid 迁移时，请先退出并卸载旧版。两版使用相同的三个 COM 标识，同时安装可能导致旧版卸载时清除新版扩展注册。检测到旧版卸载记录时，安装器会在写入文件前退出并返回 6。旧版卸载程序保留设置和安装历史。ClickAPK 会在首次运行时读取同一模式的旧配置，之后只写入新目录。

- 安装范围为当前用户。欢迎页之后的目录选择页默认使用 `%LOCALAPPDATA%\Programs\ClickAPK`。可选择其他可写文件夹，例如 `D:\Apps\ClickAPK`。安装器会检查写入权限，并拒绝覆盖其他软件的 `Uninstall.exe`。
- 升级前请从托盘退出安装版。安装器会沿用上次选择的根目录，也可在升级时改选目录。新版本注册成功后才清理原位置的旧版本。设置与历史仍保存在 `%LOCALAPPDATA%\ClickAPK`。
- 卸载注册项的 `InstallRoot` 保存用户选定的根目录，`InstallLocation` 指向其下当前的 `app-*` 版本目录。每次安装新建版本目录并写入 `ClickAPK.installed`，避免覆盖资源管理器正在使用的 DLL。快捷方式、文件关联和预览组件随本次安装更新。
- 静默安装可在 cmd 中运行 `ClickAPK-Setup-x64.exe /S /D=D:\My Apps\ClickAPK`。`/D=` 后需使用绝对路径，放在命令末尾，路径中有空格也不加引号。省略该参数时，首次安装使用默认位置，后续升级使用上次的根目录。
- 在 Windows「默认应用」中选择是否让 ClickAPK 打开 `.apk`、`.apks` 和 `.xapk`。安装器只注册候选打开方式，保留现有默认应用和其他程序的预览处理程序。动态文件图标跟随 ClickAPK 的文件关联，缩略图和预览还受资源管理器视图、缓存和系统策略影响。
- 卸载从 Windows「已安装的应用」启动。程序会清除自己注册的组件并通知资源管理器刷新。若资源管理器仍持有旧 DLL，受占用的版本目录会保留，后续安装可再次清理。可在退出登录后检查残留。安装器不会强行结束 Explorer。
- ZIP 中不含安装标记和 `ClickAPK.Shell.dll`，不会注册文件类型或加载资源管理器扩展。

## 应用内更新

安装版和便携版都带有独立更新器。构建脚本将两种包共有的文件列入 `ClickAPK.files`，记录相对路径和 SHA-256。这个内部清单用于校验替换范围。客户端下载的 EXE 或 ZIP 仍须通过同一 GitHub Release 的 `SHA256SUMS` 校验。

用户确认后，主应用从临时目录启动更新器。更新器再次校验下载包，准备完成后发出 `READY`。只有收到 `GO` 并等到主进程退出，才允许修改现有程序。新版本首次显示主窗口时发出启动回执。

- 安装版复用已有安装目录。更新器调用 NSIS 的 `/S /CLICKAPKUPDATE` 模式，延迟清理旧版本。若启动失败，更新器会尝试恢复原来的注册信息、卸载程序和快捷方式。普通安装和卸载仍按原流程处理。
- 便携版在同一卷解压并备份需要替换的文件，保留用户添加的文件。未变化的 ADB 可以继续运行。若新版确实需要替换正被占用的 ADB，请在相关任务结束后重试。

## 悬停提示、预览和图标

原生 DLL 实现 `IExtractIconW`、`IThumbnailProvider` 和 `IPreviewHandler`。保留 Windows 默认的缩略图隔离及低完整性预览宿主。预览在后台读取，切换文件时窗口可立即释放。没有可用文件名的流会临时复制到 LocalLow，最多 512 MiB。受限宿主可能无法打开网络路径或受策略保护的文件。

安装版仅为 `.apk` 注册 `IQueryInfo` 悬停提示。安装器在 ClickAPK.apk 下注册处理程序，扩展名和 SystemFileAssociations 下的共享位置均空闲时才添加共享关联。卸载时保留其他程序的处理程序。提示显示包名、版本名和版本代码，版本名缺失时显示「—」。普通请求的检查时限为 1.5 秒，资源管理器允许慢速查询时为 2.5 秒。读取失败时不返回 APK 提示文本。

扩展只调用相邻的 `ClickAPK.Inspect.exe`。工作进程通过标准输出返回 7 行 UTF-8 文本。`--shell` 依次返回应用名、包名、版本名、版本代码、最低 SDK、目标 SDK 和 Base64 编码的 PNG。`--infotip` 只填入第 2 至 4 行，不解码图标，仅在版本名引用资源时解析资源表。缺失字段保留空行。工作进程没有引用主程序或 ADB。使用独立环境块将临时目录指向 LocalLow，不更改用户或资源管理器的环境变量。

安装完成页提供独立的「重启资源管理器以刷新 APK 图标」选项，默认不勾选。静默安装和卸载不会触发此操作。用户勾选并点击「完成」后，安装器通过 Windows Restart Manager 请求重启当前桌面的 Explorer。它只登记该进程及其创建时间，并在系统确认目标是唯一可重启的 Explorer 时继续。若系统无法完成操作，用户可稍后从任务管理器重启资源管理器。

每个宿主同时最多运行 4 个检查进程，单个进程上限 512 MiB，标准输出上限 4 MiB。图标、缩略图和预览的检查时限分别为 1.4、2.8 和 4 秒。超过限制、文件损坏或资源缺失时使用通用图标或显示无法预览。操作系统自身的同步文件访问耗时可能超出检查时限。

## 验证

`python build/package.py --test-only` 运行 ZIP 路径、校验、锁定和回退测试。在 Windows 上还会执行 [进程交接测试](../tests/Updater/windows_handshake.py)，使用 .NET Framework 编译器生成两个临时测试程序，验证取消、确认、退出和新版启动回执。完整打包额外验证刚生成的便携 ZIP。

完整打包后可在任意平台使用 7-Zip 验证两份成品的校验和、载荷一致性、安装目录页顺序、安装根目录注册、CLSID、原生 DLL 和离线检查程序。验证脚本默认读取仓库根目录的 `dist/windows/`，也可用 `--dir` 指定其他目录。该步骤不会启动安装器。

```bash
python packaging/verify-dist.py --sevenzip /path/to/7zz
```

在 x64 Windows 开发者终端运行下列冒烟测试。第一个命令直接加载含原生 DLL 的完整安装目录，无须注册。第二个命令只适合一次性干净用户环境，会实际安装、重复安装验证升级、核对关联并卸载。如果已有 ClickAPK 安装记录，脚本会停止。两个命令都可用 `-SmokeExe` 指定预编译的原生测试程序。

```powershell
.\packaging\test-shell.ps1 -Payload C:\test\ClickAPK
.\packaging\test-installer.ps1 -Installer ..\dist\windows\ClickAPK-Setup-x64.exe -InstallAndRemove
```

没有 MSVC 的测试电脑可以在另一台机器预编译冒烟测试程序。将 `ShellSmoke.exe`、`packaging` 中的测试脚本和 `tests/Packages/Fixtures` 中的两个样本一起复制过去，保留相对目录结构。

```bash
mkdir -p tests/bin
"$CXX" -std=c++17 -O2 -static -s -municode src/Shell/tests/Smoke.cpp \
  -lshlwapi -lole32 -luuid -lshell32 -lgdi32 -luser32 -o tests/bin/ShellSmoke.exe
```

原生测试核对真实样本 `fixture.apk` 和 `fixture.apks` 的应用图标像素、透明度格式、异步预览绘制、尺寸调整和 COM 资源释放。另需在 Windows 10 22H2 与 11 x64 的普通用户桌面中验证以下操作。

1. 保持一个已有的默认应用，安装后验证它仍是默认程序。再手动切换到 ClickAPK，查看文件列表小图标和大缩略图。
2. 开启预览窗格，分别选中本地构建包、下载包及损坏文件。核对包名、版本和 SDK，确认仅选中文件不会启动安装或连接手机。
3. 反复切换文件并拖动预览窗格宽度，核对低完整性宿主中的渲染。下载文件的预览若受 Windows 安全策略限制，应保留系统限制。
4. 保持资源管理器打开，重新安装、卸载并检查默认应用、快捷方式和扩展注册。最后单独解压便携包，确认没有新增系统注册项。
