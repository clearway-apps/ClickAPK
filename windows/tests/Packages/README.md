# 安装包解析与选包测试

在仓库根目录运行以下命令。自动测试读取随项目提供的样例，无需连接设备、运行 ADB 或安装 Android SDK。

```sh
dotnet run --project windows/tests/Packages/Packages.Tests.csproj -c Release
```

## 样例与验收

| 文件 | 验证方式 |
|---|---|
| `Fixtures/fixture.apk` | aapt2 生成的二进制清单、紧凑资源表和自适应矢量图标。预期包名为 `dev.clickapk.fixture`，默认名称为「Click 测试」，中文名称为「安装示例」，版本为 4.2.0（42），最低 API 26。 |
| `Fixtures/fixture.apks` | bundletool 1.18.3 生成的多架构、多密度、多语言 APK 集合。自动测试将每个选中分包的内容与基准分包逐字节比较。 |
| `Fixtures/fixture.xapk` | 自带独立测试应用 `dev.clickapk.obbfixture` 和两个扩展文件。自动测试核对包名、版本和解压后数据长度。在 API 26 及以上的授权测试设备上安装并打开后，测试应用会离线核对两个文件的完整内容。预期显示绿色的 OBB PASS。红色的 OBB FAIL 表示文件缺失或内容不符。 |

测试应用不申请权限。APK 和 APKS 的启动页是系统提供的空白 Activity，适合验证安装、版本及资源预览。XAPK 的启动页由 `ObbFixture/MainActivity.java` 实现。

## 选包基准

测试中的分包文件名已用 [bundletool extract-apks](https://developer.android.com/tools/bundletool) 独立核对。对下列两组配置分别使用设备描述文件提取分包，预期如下。

| Android 设备配置 | 应选的分包文件 |
|---|---|
| SDK 35，arm64-v8a、armeabi-v7a，zh-CN，480 dpi | `base-master_2.apk`、`base-arm64_v8a_2.apk`、`base-xxhdpi_2.apk`、`base-zh_2.apk` |
| SDK 27，x86_64、x86，en，160 dpi | `base-master.apk`、`base-x86_64.apk`、`base-mdpi.apk` |

选择器读取 [bundletool 的 toc.pb 结构](https://github.com/google/bundletool/tree/master/src/main/proto)，覆盖常用的 SDK、CPU 架构、屏幕密度、语言和安装时模块。包含设备组、纹理压缩格式、国家或设备特性等额外条件的组合可能会提示不支持。没有 toc.pb 的独立分包按清单中的分包标识识别已知架构和密度，保留语言和功能分包。

## 重新生成样例

本次核对使用 Android Studio 自带的 JBR 25、Build Tools 36.1.0、NDK 28.2.13676358 和 bundletool 1.18.3。比较解包后的清单、资源、DEX 和 OBB 内容时应使用相同工具链。更换 JDK 可能改变 DEX 字节布局，每次生成的临时签名也会不同。

运行自动测试无需重建样例。修改样例源码时，在此目录下用 Bash 执行 `BuildFixtures.sh` 或 `BuildObbFixture.sh`。生成脚本要求 JDK、Android SDK、Build Tools、Python 3、zip 和 unzip。为第一份脚本额外准备 Android NDK，以及 CLASSPATH 中可用的 bundletool 和依赖。

生成时使用 `ANDROID_HOME` 定位 SDK，默认使用 Android 36.1 平台与 NDK 28.2.13676358，可通过 `ANDROID_JAR` 和 `ANDROID_NDK_HOME` 指定其他版本。将 Build Tools 所在目录加入 PATH。每次生成使用新的临时签名密钥并覆盖对应的样例文件，先后两次生成的应用无法直接覆盖升级。
