# Contributing to ClickAPK

Issues and pull requests are welcome in English or Simplified Chinese. 欢迎使用中文或英文提交问题和改动。

## Report a problem

Search existing issues first. Include your ClickAPK version or commit, operating system and processor, file type, steps to reproduce, expected result and actual result. For installation problems, add the Android version, USB or wireless connection, and whether you used bundled or local ADB. For Finder previews, say whether the problem affects the Space bar preview, thumbnails or both.

Share only enough of the error message to reproduce the problem. Remove device serial numbers, addresses, pairing codes, usernames, private paths and signing details. Do not upload private APKs or credentials. A small example you have permission to share is usually easier to diagnose.

## Test a change

Keep platform changes in [macos/](macos/README.md) or [windows/](windows/README.md). The repository root holds shared documentation and licenses. The Python scripts in [scripts/](scripts/) validate the macOS and Windows release processes.

Run the following commands from the repository root for macOS changes.

```sh
swift run --package-path macos ClickAPKTestRunner
./macos/scripts/build_app.sh --output-dir dist/local
```

The build writes to `dist/local`. Keep `--output-dir` to protect an installed copy. See the [build instructions](README.md#build-from-source) for an offline build.

For Windows changes, run `python3 windows/build/package.py --test-only` from the repository root. See the [Windows guide](windows/README.md) for dependencies and packaging into `dist/windows/`. Report whether you tested on Windows or cross-compiled.

For release changes, run `python3 -B -m unittest discover -s scripts -p 'ci*release_tests.py'` from the repository root. The tests simulate GitHub operations without publishing anything.

- For parser or Quick Look changes, try both valid and incomplete inputs. Check Finder previews separately from installation and make sure previewing never invokes ADB.
- For device changes, cover no ready devices, one authorized device and multiple devices. Use an emulator or dedicated test device. Opening a package with one target can start installation immediately.
- For conflict handling, exercise cancellation and device changes. Use disposable data if testing uninstall and reinstall.

## Open a pull request

Describe the problem, what changed and how you tested it. Note anything you could not verify. Include redacted screenshots for visible changes when useful. Keep the [English](README.md) and [Chinese](README_zh_CN.md) guides in sync for changes to user-facing behavior. Add relevant notes under `[Unreleased]` in the [macOS](CHANGELOG.md) or [Windows](windows/CHANGELOG.md) changelog.

Keep build output, private signing material, personal settings and device logs out of commits. Review the [license](LICENSE) and [third-party notices](THIRD_PARTY_NOTICES.md) before adding dependencies. Maintainers can follow the [release guide](docs/RELEASING.md) to rehearse a release.
