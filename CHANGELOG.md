# Changelog

## [1.3.0]

**从旧版升级请先手动安装 1.3.0。** 此后 macOS 和 Windows 共用一个正式版，均支持应用内更新。

**Install 1.3.0 manually if you are upgrading.** Both apps now share one release and support future in-app updates.

- 新增应用内更新。启动后自动下载并校验对应架构的 DMG，安装队列空闲且主窗口在前台时提示更新。可在「设置 → 应用更新」中手动检查。
- 同一台手机重新连接后，可以再次「启动应用」或打开应用详情。ClickAPK 会核对原设备和 Android 用户，连接变化时会停止自动启动。
- 本版同时提供 Apple 芯片和 Intel 版本，构建号为 4。

- ClickAPK downloads and verifies the matching DMG in the background. When the queue is clear and the main window is in front, choose **Run Update** to restart or **Later** to keep working. Check again in **Settings → Application Updates**.
- **Launch App** and app info now verify the original device and Android user. After reconnecting the same phone, you can use either action without reinstalling. Automatic launch stops if the connection changes.

## [1.2.0]

### ClickAPK for macOS · Build 3

- Press **Space** in Finder to preview APK, APKS and XAPK files without connecting a device. Quick Look now reads localized app names and renders icons with nested insets and gradients, including LanView’s.
- Follow the system language or choose English or Simplified Chinese in **Settings → Language**. Reopen Quick Look to see the same language in Finder.
- Install over USB or Wi-Fi, compare installed versions and review conflicts before uninstalling. Batch installs keep your device selection after a disconnect and pause the queue during a retry.
- Bring over settings and installation history from ClickAndroid. ClickAPK checks GitHub for stable updates at launch and lets you choose when to install them.

**Package support.** For APKS and XAPK, choose a set of APKs compatible with your device. ClickAPK for Mac does not copy OBB expansion files.

**Windows (source only).** The experimental Windows app and File Explorer preview also support English and Simplified Chinese.
