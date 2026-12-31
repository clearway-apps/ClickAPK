# Releasing ClickAPK

Starting with **v1.3.0**, macOS and Windows share one stable GitHub release. Both updaters check [Latest](https://github.com/clearway-apps/ClickAPK/releases/latest). Each release has one annotated `vX.Y.Z` tag, four packages and a single `SHA256SUMS` file.

| Trigger in `clearway-apps/ClickAPK` | Result |
| --- | --- |
| Branch push or pull request | Run [source checks](../.github/workflows/ci.yml) with read-only access. |
| Run [release.yml](../.github/workflows/release.yml) manually on `main` | Build and verify all four packages. Assemble one candidate for review. |
| Push the reviewed annotated `vX.Y.Z` tag | Publish the exact candidate as **Latest** without rebuilding. |

## Release files and in-app updates

| Client | File selected from the release |
| --- | --- |
| macOS · Apple silicon | `ClickAPK-X.Y.Z-macos-arm64.dmg` |
| macOS · Intel | `ClickAPK-X.Y.Z-macos-x86_64.dmg` |
| Windows x64 · installed | `ClickAPK-X.Y.Z-windows-x64-setup.exe` |
| Windows x64 · portable | `ClickAPK-X.Y.Z-windows-x64-portable.zip` |

[release_ci.py](../scripts/release_ci.py) writes one SHA-256 entry per exact filename to `SHA256SUMS`. Each package must fit within 256 MiB and the manifest within 64 KiB. Both clients verify the selected download against this manifest and check any SHA-256 digests supplied by GitHub. The packages and checksums come from the same account, so these checks cannot independently authenticate the publisher.

Include the appropriate updater in every package. Both Windows packages also need the internal `ClickAPK.files` manifest. Users of macOS 1.2.0 and Windows 1.0.0 install the first updater-enabled release manually.

## Repository configuration

- Set `main` as the default branch. Require review of changes to this branch, especially workflows and packaging scripts. Restrict write access to trusted maintainers.
- Configure active [tag rulesets](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-rulesets/creating-rulesets-for-a-repository) for `v*`. Limit creation to release maintainers and block tag updates and deletions. Use separate rulesets if the creation bypass would also allow updates. A tag can carry its own workflow code, so this restriction matters.
- Create the **release** [environment](https://docs.github.com/en/actions/how-tos/deploy/configure-and-manage-deployments/manage-environments) before pushing tags. Allow only selected tags matching `v*`, with no branch rule. A required reviewer is optional if a second approval is desired.
- Enable [immutable releases](https://docs.github.com/en/code-security/concepts/supply-chain-security/immutable-releases) before publishing. Published tags and their assets will then be locked. Keep the default workflow token read-only and allow the publishing job to request `contents: write` and `actions: read`. No personal token, signing certificate or private key is needed.
- Allow the pinned GitHub-owned actions and standard macOS, Windows and Ubuntu runners. The Mac jobs select Xcode 26.6 with `DEVELOPER_DIR`. Before changing it, check both [Apple silicon](https://github.com/actions/runner-images/blob/main/images/macos/macos-26-arm64-Readme.md) and [Intel](https://github.com/actions/runner-images/blob/main/images/macos/macos-26-Readme.md) images and update both Mac jobs together. Each Mac release build records its commit, image, architecture, OS, Xcode, Swift, SDK, ADB and DMG digest in the run summary.

## Prepare the shared version

1. Set the same three-part version, for example `1.3.0`, in [Desktop.csproj](../windows/src/Desktop/Desktop.csproj) and all three [macOS Info plists](../macos/Resources). Set `assemblyIdentity` in [app.manifest](../windows/src/Desktop/app.manifest) to the corresponding four-part version, such as `1.3.0.0`. Use a version higher than the previous release. Increase the positive integer `CFBundleVersion` in all three plists together.
2. Add a nonempty `## [X.Y.Z]` or `## [X.Y.Z] - YYYY-MM-DD` section above earlier versions in the [main changelog](../CHANGELOG.md) and [Windows changelog](../windows/CHANGELOG.md). The release page combines these sections under macOS and Windows headings.
3. Review screenshots, package fixtures, [Android brand guidelines](https://developer.android.com/distribute/marketing-tools/brand-guidelines), [third-party notices](../THIRD_PARTY_NOTICES.md) and [Windows dependencies](../windows/build/notices/Components.txt). Check the Platform-Tools archives pinned in [adb.lock](../macos/scripts/adb.lock) and [package.py](../windows/build/package.py). Preserve upstream signatures and notices. For a new Mac archive, verify it against Google's SDK repository metadata and update all three digests in `adb.lock` together.
4. Run the following checks from the Git root with Python 3.9 or later. The source check inspects tracked and non-ignored untracked files in the working tree. Review the file list and Git history separately for secrets, personal data and build output.

   ```sh
   python3 -B scripts/rehearse_macos.py --check-source
   python3 -B -m unittest discover -s scripts -p 'ci*release_tests.py'
   python3 -B scripts/release_ci.py version
   ```

## Local checks

Local builds help test each platform independently. Only the combined GitHub Actions candidate can be promoted.

### macOS

For an offline rehearsal on a Mac with Swift, place the pinned Platform-Tools ZIP in `macos/.deps/` or set `CLICKAPK_ADB_ARCHIVE` to the ZIP path. Run from the repository root.

```sh
python3 -B scripts/rehearse_macos.py
```

The script copies the reviewed source files to a temporary directory, runs the release, Swift and updater tests, then builds and verifies both DMGs. It leaves a new directory under `dist/rehearsals/` on success. Review `build.txt` and the local source ZIP. From that directory, verify the source ZIP and the two-image local manifest.

```sh
shasum -a 256 -c SOURCE-SHA256SUMS
(cd candidate && shasum -a 256 -c SHA256SUMS)
```

To check just the native image, run the [packager](../macos/scripts/package_dmg.sh) and [verifier](../macos/scripts/verify_release.sh) from the repository root.

```sh
version="$(python3 -B scripts/release_ci.py version)"
arch="$(uname -m)"
./macos/scripts/package_dmg.sh --output-dir dist/release
./macos/scripts/verify_release.sh "dist/release/ClickAPK-$version-macos-$arch.dmg" "$arch" "$version"
```

### Windows

Run the [Windows offline tests](../windows/README.md) and follow the [packaging guide](../windows/packaging/README.md) for a local x64 build. The local `dist/windows/SHA256SUMS.txt` covers the installer, portable ZIP and `ClickAPK-Windows-Tests.zip`. Keep this test kit and its local checksum file out of the release.

## Rehearse and review both platforms

1. Merge the reviewed changes to `main`. Open [the release workflow](https://github.com/clearway-apps/ClickAPK/actions/workflows/release.yml), select **Run workflow**, choose **main** and start the manual run (`workflow_dispatch`). This creates no tag or release.
2. After source checks, the Apple silicon, Intel and Windows builds run in parallel. Each Mac runner verifies its native DMG. The `windows-2022` runner builds and tests the x64 packages, verifies the unsigned ClickAPK binaries and smoke-tests the extracted Explorer extension without registering it.
3. Download `candidate-<attempt>` from the successful run summary. Confirm the commit and attempt. The archive should contain exactly the four versioned files above and `SHA256SUMS`. The workflow requests seven days of retention. Signed-in readers can download public repository artifacts, so keep confidential material out of all packages.
4. Extract all five files together. On a Mac, compare the first digest below with the run summary and check that all four packages pass.

   ```sh
   shasum -a 256 SHA256SUMS
   shasum -a 256 -c SHA256SUMS
   ```

   On Windows, compare the hash of `SHA256SUMS` with the summary and the other four hashes with the corresponding entries in that file.

   ```powershell
   Get-ChildItem -File | Get-FileHash -Algorithm SHA256 | Format-List
   Get-Content -LiteralPath .\SHA256SUMS
   ```

5. Complete a [Mac acceptance record](MACOS_ACCEPTANCE.md) for each DMG on matching hardware. Test both Windows packages on Windows 10 22H2 and Windows 11 x64 using the [Windows checklist](../windows/tests/验收说明.txt) and test tools from the same commit. The Mac builds use ad hoc signing and lack Apple notarization. Windows can warn about an unknown publisher. Follow [Apple’s safety guidance](https://support.apple.com/en-us/102445) and keep system protections enabled.
6. Test **Later** and **Run Update** on disposable installations with the updater. Check that installation tasks finish uninterrupted, the new app starts with the previous settings and a failed launch triggers rollback. Test live downloads once a newer release is available.

**Stop here for a rehearsal.** A rehearsal with only `[Unreleased]` notes omits the tag commands. If any input changes, run the workflow again on the new commit and review the new candidate.

## Publish the reviewed candidate

1. Confirm that the local `origin` points to `clearway-apps/ClickAPK`. Use the exact tag commands from the approved run summary. The annotated tag points directly to the reviewed commit. Its `Rehearsal` field records the manual run ID and its `SHA256SUMS` field records the SHA-256 digest of the combined manifest.
2. **Pushing the tag authorizes publication for both platforms.** Push the single `vX.Y.Z` tag from a maintainer account. Lightweight tags lack the required fields. A push by another workflow using [GITHUB_TOKEN](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/trigger-a-workflow) normally does not trigger the tag workflow.
3. Watch the tag run. The read-only job checks the annotation, commit in `main` history, shared version and successful rehearsal. The publishing job downloads the reviewed candidate, repeats the checks and matches the manifest digest to the tag. It uploads missing assets to the matching draft and verifies GitHub's filenames, sizes and SHA-256 digests before publishing the draft as **Latest**.
4. Open [Latest](https://github.com/clearway-apps/ClickAPK/releases/latest) and confirm the version, both DMGs, installer, portable ZIP and `SHA256SUMS`. With earlier updater-enabled builds, verify each client selects and validates the correct package.

## Recover safely

| Situation | Action |
| --- | --- |
| Rehearsal failed or expired before tagging | Start a new manual run or rerun **all** jobs. Each attempt has its own artifacts. Test all four packages again and use only the new summary. |
| Tag run stopped before publication | Keep the tag unchanged. Check the run ID, commit and hashes. Rerun the tag workflow for transient failures while the reviewed candidate remains valid. Only an unchanged draft with matching title, release notes, prerelease flag and assets can resume. Moving a tag does not authorize publication. |
| Incorrect or incomplete draft asset | Keep the draft unpublished. Review its tag, asset list and checksums. An authorized maintainer can remove a confirmed bad asset from the draft and retry. The workflow never overwrites conflicts. |
| Candidate expired or changed after tagging | Prepare a higher version and build, then rehearse again. Do not retarget the old tag or promote an unreviewed rebuild. |
| Publication timed out or Latest is incorrect | Check the release and its assets before retrying. A retry of an identical published version leaves Latest untouched. Resolve an incorrect Latest marker in GitHub after checking the intended version. |
| A published build has a defect | If needed, mark the last known good release containing both platforms as Latest. Publish the fix under a higher version and build. This does not downgrade installed apps. |

## Historical releases

- **v1.2.0 (Mac build 3)** shipped only the Apple silicon DMG from [run 52449531614](https://github.com/clearway-apps/ClickAPK/actions/runs/52449531614), built at `948f812d4ba06d6dcccc87838566c0f91b325637`. Its tag points to the following release-metadata commit and identifies the single-image manifest. This was a one-time exception.
- **v1.0.0-windows** used a separate Windows prerelease tag and `SHA256SUMS.txt`. Starting with v1.3.0, publish both platforms together under the shared stable tag.
