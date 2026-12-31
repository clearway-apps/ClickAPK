# macOS candidate acceptance

Keep a separate local copy of this record for each Mac. Use the exact [reviewed candidate](RELEASING.md), record any failure and repeat the checks if the bytes change. Leave untested items pending. Do not include serial numbers, personal paths, IP addresses or pairing codes.

| Evidence | Result |
| --- | --- |
| Version and build | |
| Commit, rehearsal run and attempt, or local source ZIP SHA-256 | |
| Mac chip and macOS version | |
| DMG filename and SHA-256 | |
| SHA-256 of the reviewed `SHA256SUMS` | |
| First launch and second launch | Pending |
| Finder previews and thumbnails | Pending |
| System language, manual switching and persistence | Pending |
| ADB source and hardware tests | Pending |
| Batch targets after disconnect, manual selection and retry | Pending |
| Update and settings migration | Pending |

## Before connecting a phone

1. On a clean test Mac without the author's certificates, Android SDK or system ADB, download the matching candidate in a browser. Compare the manifest digest to the review record and run `shasum -a 256 -c SHA256SUMS` in the folder containing all four release packages. Stop on any mismatch.
2. Drag the app to Applications on that test Mac and eject the DMG. Record any macOS prompt on first launch. Relaunch once. Follow [Apple's guidance](https://support.apple.com/en-us/102445) and leave system protections enabled.
3. Check that **Settings → Language** defaults to **Follow System**. Expect Simplified Chinese for Chinese system languages and English otherwise. Switch to each language, check the main window and settings, then close and reopen Quick Look on a package. Confirm the fields match the selected language. Quit and relaunch to check persistence. Switch back to Follow System.
4. In Finder select each [shared fixture](../windows/tests/Packages/Fixtures/) and press Space. Confirm the following fields and check the thumbnail. For `fixture.apk` expect “安装示例” in Chinese and the APK's default name “Click 测试” in English. Do not double-click. Record whether either extension needed enabling in System Settings. Previewing must work offline without starting an install.

| Sample | Package | Version name (code) | APK count | Thumbnail |
| --- | --- | --- | --- | --- |
| `fixture.apk` | `dev.clickapk.fixture` | 4.2.0 (42) | 1 | Application icon |
| `fixture.apks` | `dev.clickapk.fixture` | 4.2.0 (42) | 22 | Application icon |
| `fixture.xapk` | `dev.clickapk.obbfixture` | 4.2 (42) | 1 | Document icon fallback |

## With an authorized test device

- Confirm the ADB path in settings points inside the application. Test no device, unauthorized, disconnected, one ready device and multiple ready devices. With one device, opening a package can begin installation immediately.
- Use a disposable APK on a dedicated device, then a base APK and compatible splits for that device. The shared APKS includes multiple configurations. Use it for preview only. macOS extracts all included APKs and does not transfer XAPK expansion files.
- Check a custom ADB path, automatic discovery and the bundled-first option separately. Restore the original settings. Cancel uninstall prompts whenever data must be preserved.
- On a separate test installation, upgrade from the previous build. Check history, preferences, file associations and both Finder extensions. Confirm a simulated update waits during device or conflict selection. With two updater-enabled builds, use the older app to check a newer release. Verify the correct DMG is selected. Check that Later keeps the current app running, then use Review Update and Run Update to restart into the expected version. Verify that a failed launch restores the old app or preserves the backup if the new process is still running.

## Batch and reconnect checks

Use two disposable targets, A and B, and two trusted packages with different application IDs. Record whether each run used simulated ADB, an emulator or physical devices. Use the installed package list on each test device to verify the result.

| During the test | Expected outcome |
| --- | --- |
| Open one package when A is the only ready device. | Installation starts on A. |
| After installing on A, connect only B. Try **Launch App** and app info on A’s completed task. | Both actions request the original device. Nothing opens on B. |
| Reconnect A alongside B, using the same Android user. Repeat both actions. | The app and its details open on A only. Switching Android users blocks both actions. |
| Change A’s transport ID before automatic launch. | Installation stays successful. Automatic launch stops and the task log explains why. |
| With both devices ready, clear every selection and wait through two refreshes. | Neither device becomes checked again. |
| Select A for a batch. Disconnect it between packages, wait for an empty scan, then connect only B. | The next package waits for confirmation. B is unchecked and receives nothing. |
| Repeat with A returning before any other device. | The next package may continue on A. |
| Confirm both devices and disconnect one before the next scan. | Review the remaining selection before installing the next package. |
| Retry a failed first package immediately. | The retry finishes before the next package starts. The next package runs once. |
| Receive an update while selecting a device, confirming a conflict or waiting for the next package. | No update prompt takes focus during the task. |
