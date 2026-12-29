# Changelog

## [Unreleased]

The macOS and Windows apps now share the ClickAPK name. Both can read preferences and installation history from the previous desktop builds.

Both apps follow the system language by default. Choose English or Simplified Chinese in Settings. Finder Quick Look and the installed Windows app’s File Explorer preview use the same choice.

### macOS

- Preview APK, APKS and XAPK metadata in Finder with Quick Look. Finder can also show the app icon as a thumbnail. The renderer now handles nested insets and gradients in icons such as LanView’s.
- Open a package to install it on one ready Android device or choose several devices. Pair supported Android phones over Wi-Fi or connect by USB.
- Keep batch installs on the selected devices after a disconnect. Refreshes preserve a cleared selection, and retrying a failed install pauses the next package.
- Compare installed versions, review conflicts before uninstalling and retry installations from local history.
- Check GitHub for a newer stable version at launch and offer to open its release page for a manual update.

### Windows

- The experimental x64 desktop app, Explorer extensions, tests and packaging scripts are available as source code. No Windows binaries are published.
