# ClickAPK licenses and credits

Copyright © 2026 Clearway. The project's own source code is distributed under the GNU General Public License, version 3. See [LICENSE](LICENSE). Third-party materials retain their respective terms.

## Android and the application icon

Android is a trademark of Google LLC. ClickAPK is an independent project and is not affiliated with or endorsed by Google.

The reference artwork and the application icons were created using AI tools. The artwork depicts a green robot looking over a white ledge.

The Android robot is reproduced or modified from work created and shared by Google and used according to terms described in the [Creative Commons 3.0 Attribution License](https://creativecommons.org/licenses/by/3.0/).

See the [Android brand guidelines](https://developer.android.com/distribute/marketing-tools/brand-guidelines). These credits do not grant trademark rights.

## Android Debug Bridge for macOS

ClickAPK uses adb as a separate executable. The macOS package includes the original universal adb binary signed by Google. The app builder checks its SHA-256 and signature and does not modify the executable.

- Component: Android Debug Bridge, from Android SDK Platform-Tools 37.0.3 for macOS.
- Source archive: [platform-tools_r37.0.3-darwin.zip](https://dl.google.com/android/repository/platform-tools_r37.0.3-darwin.zip).
- Upstream project: [Android Open Source Project, packages/modules/adb](https://android.googlesource.com/platform/packages/modules/adb/).
- The archive’s notice for `/bin/adb` credits The Android Open Source Project (2006–2009) and specifies the Apache License, Version 2.0. Other components have their own notices. See also [SDK terms, sections 3.4 and 3.5](https://developer.android.com/tools/releases/platform-tools).
- [macos/scripts/adb.lock](macos/scripts/adb.lock) records the SHA-256 digests of the archive, adb executable and complete upstream notice. Standalone application builds with `--no-bundle-adb` omit this component.

In the distributed Mac app, open **Show Package Contents → Contents → Resources → licenses** to read `ADB-NOTICE.txt` (the complete, unedited Platform-Tools notice), `ADB-source.properties`, `THIRD_PARTY_NOTICES.md` and `LICENSE`. The rest of the SDK is not included.

## Windows source preview

The Windows build uses NuGet dependencies including SkiaSharp, Microsoft libraries, and the tools described in [windows/build/notices/Components.txt](windows/build/notices/Components.txt). Static notices are in [windows/build/notices](windows/build/notices/). The packaging scripts collect additional original notices from the selected dependencies. The initial macOS release does not distribute a Windows installer or its dependencies.

The three small Android package samples in [windows/tests/Packages/Fixtures](windows/tests/Packages/Fixtures/) are for automated testing. The [fixture documentation](windows/tests/Packages/README.md) describes the sources, tools and generation scripts.
