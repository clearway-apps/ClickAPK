<p align="center"><img src="snapshots/app-icon-rounded.png" width="112" height="112" alt="ClickAPK green robot"></p>
<h1 align="center">ClickAPK</h1>
<p align="center">Preview APKs in Finder or File Explorer, then install them on Android™ phones and emulators.</p>
<p align="center"><strong>English</strong> · <a href="README_zh_CN.md">简体中文</a></p>
<p align="center">
  <img src="snapshots/macos.svg" alt="macOS 13+">
  <a href="LICENSE"><img src="snapshots/license.svg" alt="License GPL-3.0"></a>
  <a href="https://t.me/clickapk_chat"><img src="snapshots/telegram.svg" alt="Join ClickAPK Chat on Telegram"></a>
  <a href="https://linux.do/"><img src="snapshots/linux-do.svg" alt="Visit the LINUX DO community"></a>
</p>
<p align="center">
  <a href="#what-clickapk-does">What it does</a> ·
  <a href="#apk-previews">APK previews</a> ·
  <a href="#download">Download</a> ·
  <a href="#quick-start">Quick start</a> ·
  <a href="macos/README.md">macOS source</a> ·
  <a href="windows/README.md">Windows source</a>
</p>

<p align="center">
  <img src="snapshots/overview-en.svg" width="760" alt="ClickAPK showing an APK selected in Finder with its package name, version and SDK information">
</p>
<p align="center"><sub>Select an APK in Finder to see its package details.</sub></p>
<p align="center">
  <img src="snapshots/install-success-en.png" width="760" alt="ClickAPK showing a successful installation with options to launch the app, view logs and switch devices">
</p>
<p align="center"><sub>Install it and manage the connected device from the same window.</sub></p>

## What ClickAPK does

ClickAPK is a desktop tool for inspecting and installing Android packages. It puts package details and device installation in one workflow for development testing, everyday installs and multiple Android devices.

- **Inspect a package first.** Select an `.apk`, `.apks` or `.xapk` file to see its icon, package name, version and SDK levels.
- **Install after connecting.** Use USB or wireless debugging to install a trusted package on an Android phone or emulator, including several devices at once.
- **Fits into the file manager.** macOS adds Finder Quick Look, while Windows adds File Explorer previews and file associations.
- **ADB included.** Release builds are ready to use after download, with no extra setup needed to inspect or install a package.

## APK previews

These examples show the preview for common package formats. Previewing reads the local file only. It does not start an installation and does not require a phone.

<table>
  <tr>
    <td align="center"><img src="snapshots/quick-look.png" width="250" alt="ClickAPK preview of an APK with package name, version and Android SDK information"><br><sub>APK · single package</sub></td>
    <td align="center"><img src="snapshots/quick-look-apks.png" width="250" alt="ClickAPK preview of an APKS split package with package name, version and SDK information"><br><sub>APKS · split package</sub></td>
    <td align="center"><img src="snapshots/quick-look-xapk.png" width="250" alt="ClickAPK preview of an XAPK package with package name, version and SDK information"><br><sub>XAPK · bundled package</sub></td>
  </tr>
</table>

<p align="center">
  <img src="snapshots/main-window.png" width="540" alt="ClickAPK main window for dropping an APK, APKS or XAPK package and installing it to an Android device">
</p>
<p align="center"><em>Drop a package into ClickAPK to install it on a connected Android phone or emulator.</em></p>
## Download

[ClickAPK v1.3.0](https://github.com/clearway-apps/ClickAPK/releases/tag/v1.3.0) supports macOS 13 or later, Windows 10 22H2 and Windows 11 x64. Install this release manually if you’re upgrading from an older version. Future updates can run in the app.

| Platform | Download |
| --- | --- |
| macOS · Apple silicon (M series) | [ARM64 disk image](https://github.com/clearway-apps/ClickAPK/releases/download/v1.3.0/ClickAPK-1.3.0-macos-arm64.dmg) |
| macOS · Intel | [Intel disk image](https://github.com/clearway-apps/ClickAPK/releases/download/v1.3.0/ClickAPK-1.3.0-macos-x86_64.dmg) |
| Windows x64 | [Installer](https://github.com/clearway-apps/ClickAPK/releases/download/v1.3.0/ClickAPK-1.3.0-windows-x64-setup.exe) · [Portable ZIP](https://github.com/clearway-apps/ClickAPK/releases/download/v1.3.0/ClickAPK-1.3.0-windows-x64-portable.zip) |

[SHA256SUMS](https://github.com/clearway-apps/ClickAPK/releases/download/v1.3.0/SHA256SUMS) covers all four files. Check **Apple menu → About This Mac** for your chip or processor.

**Verify the download.** In Terminal, type `shasum -a 256` followed by a space, drag the DMG into the window and press Return. Compare the result with the entry for that file in `SHA256SUMS`. If they differ, discard the DMG.

**First launch.** This build uses ad hoc signing and has no Apple notarization. macOS may block it. Verify the source and read [Apple’s app safety guidance](https://support.apple.com/en-us/102445) before deciding whether to open the app. Leave system protections enabled.

**Upgrading from ClickAndroid on Mac.** Quit the old app first. ClickAPK imports its installer preferences on first launch and uses the same installation history. If you used the old app as your default, select ClickAPK again under **Settings → File Associations**.

**Windows x64.** The installer includes File Explorer previews. Extract the entire portable ZIP before launching. Both builds are unsigned. Windows may warn about an unknown publisher. Follow the [Windows verification guide](windows/README.md) and keep system protections enabled.

## Quick start

ClickAPK follows the system language on macOS and Windows. Chinese language settings use Simplified Chinese. All other languages use English. To switch manually, open **Settings → Language**. Reopen Quick Look in Finder or the preview pane in File Explorer to see the change. The portable Windows app keeps its own setting.

1. **Open ClickAPK.** If using a DMG, drag ClickAPK into Applications, eject the disk image, then open the app from Applications.
2. **Inspect a package.** Select an `.apk`, `.apks` or `.xapk` file in Finder and press **Space**. Quick Look shows the icon, package name, version and SDK levels when available. The preview reads the file locally without running ADB or starting an installation. No phone is required. If you only see a generic icon, check the [Quick Look extensions in System Settings](https://support.apple.com/guide/mac-help/mtusr003/mac).
3. **Connect your device.** Enable USB debugging in Android’s developer options. Use a data cable, unlock the device and approve the debugging prompt only for a computer you trust. For [wireless debugging](https://developer.android.com/tools/adb#wireless-android11) on Android 11+ phones, connect both devices to the same Wi-Fi network. Use **Wireless** to pair by code, then connect using the port shown on the main wireless debugging screen.
4. **Install a trusted package.** With one ready device, opening a package in ClickAPK starts installation immediately. Drop the file into ClickAPK, press **⌘O** to choose it, or use **Open With → ClickAPK** in Finder. To install by double-clicking, set ClickAPK as the default under **Settings → File Associations**.

| Ready devices | What happens when you open a package |
| --- | --- |
| One | ClickAPK installs to that device. An emulator counts as a device. |
| Several | Review the selection and confirm. ClickAPK can install on multiple devices in parallel. |
| None | ClickAPK keeps checking. Installation can start automatically once a single device is ready. |

**During a batch**, ClickAPK keeps the original targets. If a selected device disconnects and only another device is available, the next package waits for you to confirm the selection. Clearing all selections also survives automatic refreshes.

After a successful install, use **Launch App** or open the Android app details. Both actions stay on the original device and Android user. If you switch phones, reconnect the original phone and try again. Installation history stays on your Mac. Keep the original files if you want to reinstall from history.

### Packages and troubleshooting

- **Split APKs.** Select the base APK and its matching splits together. ClickAPK groups loose APKs by package name and queues separate apps. For APKS and XAPK archives, macOS installs the enclosed APKs. Use a set that matches your device. The Mac app does not copy OBB expansion files.
- **ADB.** Distribution builds include Android Debug Bridge. In **Settings → ADB**, check the active path, select a local executable or prefer the bundled copy. If a device is missing, check the cable and the authorization prompt on the phone.
- **Conflicts.** Android can reject an update if signatures differ or the version is older. If ClickAPK offers to uninstall and retry, check the device, Android user and package name first. **Uninstalling can permanently erase that user’s app data.** Cancel if you need to keep it. Reinstallation can still fail.
- **Updates to ClickAPK.** Builds with the updater check GitHub once at launch. macOS downloads the stable DMG for your architecture. Windows downloads the matching installer or portable ZIP from the same release. After SHA-256 verification, the main window offers **Run Update** and **Later** when it’s in front and the queue is clear. Only **Run Update** replaces and restarts ClickAPK. Check again in **Settings → Application Updates** on macOS or from the Windows toolbar.

## Community and feedback

Ask questions in [ClickAPK Chat](https://t.me/clickapk_chat) in English or Chinese. Follow [Clearway Updates](https://t.me/clearway_apps) on Telegram for releases and beta invitations.

For reproducible bugs or feature requests, [open a GitHub issue](https://github.com/clearway-apps/ClickAPK/issues/new/choose). Hide device serial numbers, pairing codes and personal file paths in screenshots. Keep private APKs out of public discussions.

## Build from source

Use macOS with the Xcode command line tools, the macOS SDK and Swift 5.9 or later. Run these commands from the repository root.

```sh
swift run --package-path macos ClickAPKTestRunner
./macos/scripts/build_app.sh --output-dir dist/local
```

With `--output-dir`, the default is `CLICKAPK_SIGNING_MODE=adhoc`. This builds `dist/local/ClickAPK.app` with both Quick Look extensions and leaves the copy in Applications untouched. The first build downloads and verifies the Platform-Tools version pinned in [adb.lock](macos/scripts/adb.lock).

To bundle ADB offline, supply the original macOS Platform-Tools ZIP matching that file. Replace the path below with yours.

```sh
CLICKAPK_ADB_ARCHIVE="/path/to/platform-tools_r37.0.3-darwin.zip" \
  ./macos/scripts/build_app.sh --output-dir dist/local
```

For a local build without ADB, add `--no-bundle-adb` and select your own ADB before installing packages. Release DMGs require bundled ADB.

**Keep `--output-dir` for testing.** Running `build_app.sh` with no arguments or with `--install` defaults to the self-signed installation workflow. On success, it replaces `/Applications/ClickAPK.app`, registers its extensions and moves matching legacy app copies to the Trash.

```sh
# Build a DMG for the current Mac
./macos/scripts/package_dmg.sh --output-dir dist/release

# Target Intel explicitly
./macos/scripts/package_dmg.sh --arch x86_64 --output-dir dist/release
```

Both scripts accept `--arch arm64` or `--arch x86_64`. See the [release guide](docs/RELEASING.md) for an offline rehearsal of both architectures and the release procedure.

## Repository layout

| Location | Contents |
| --- | --- |
| [macos/](macos/README.md) | Swift package, Finder extensions, tests and Mac build scripts. |
| [windows/](windows/README.md) | Independent Windows solution, Explorer extensions, tests and packaging tools. |
| [scripts/](scripts/) · [Workflows](.github/workflows/) | Python release checks and GitHub Actions for both platforms. |
| `dist/` | `dist/local/` holds the Mac app, `dist/release/` the DMGs and `dist/windows/` the Windows builds. |

[Changelog](CHANGELOG.md) · [Contributing](CONTRIBUTING.md) · [Third-party notices](THIRD_PARTY_NOTICES.md)

© 2026 Clearway · [GNU General Public License v3.0](LICENSE)

Android is a trademark of Google LLC. ClickAPK is an independent project.
