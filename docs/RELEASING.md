# Releasing ClickAPK

The [source checks](../.github/workflows/ci.yml) run on branch pushes and pull requests with read-only repository access. Each platform has its own version, changelog, manual rehearsal and tag. The Mac app checks GitHub's Latest release for updates. [Windows](#windows) always publishes a prerelease and leaves Latest unchanged.

| Trigger in `clearway-apps/ClickAPK` | Result |
| --- | --- |
| Run [Windows release](../.github/workflows/windows-release.yml) on `main` | Build and verify an unsigned x64 installer, portable ZIP and SHA-256 manifest. |
| Push a reviewed, annotated `vX.Y.Z-windows` tag | Publish the reviewed Windows files as a prerelease. |
| Run [macOS release](../.github/workflows/release.yml) on `main` | Build two DMGs and a SHA-256 manifest for review. |
| Push a reviewed, annotated `vX.Y.Z` tag | Publish the reviewed Mac files as Latest. |

## Configure the repository before the first release

- Set `main` as the default branch. Require review of changes to this branch, especially workflows and packaging scripts. Restrict write access to trusted maintainers.
- Configure active [tag rulesets](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-rulesets/creating-rulesets-for-a-repository) for `v*`. Limit creation to release maintainers and block tag updates and deletions. Use separate rulesets if the creation bypass would also allow updates. A tag can carry its own workflow code, so this restriction matters.
- Create the **release** [environment](https://docs.github.com/en/actions/how-tos/deploy/configure-and-manage-deployments/manage-environments) before pushing tags. Allow only selected tags matching `v*`, with no branch rule. A required reviewer is optional if a second approval is desired.
- Enable [immutable releases](https://docs.github.com/en/code-security/concepts/supply-chain-security/immutable-releases) before publishing. Published tags and their assets will then be locked. Keep the default workflow token read-only and allow the publishing job to request `contents: write` and `actions: read`. No personal token, signing certificate or private key is needed.
- Allow the pinned GitHub-owned actions and standard macOS, Windows and Ubuntu runners. The Mac jobs select Xcode 26.6 with `DEVELOPER_DIR`. Before changing it, check both [Apple silicon](https://github.com/actions/runner-images/blob/main/images/macos/macos-26-arm64-Readme.md) and [Intel](https://github.com/actions/runner-images/blob/main/images/macos/macos-26-Readme.md) images and update both Mac jobs together. Each Mac release build records its commit, image, architecture, OS, Xcode, Swift, SDK, ADB and DMG digest in the run summary.

## Windows

### Rehearse the unsigned x64 packages

1. Set `Version` in [Desktop.csproj](../windows/src/Desktop/Desktop.csproj) to a three-part number higher than the last Windows release. Add a matching top version section such as `## [1.0.0]` to the [Windows changelog](../windows/CHANGELOG.md). Its contents appear on the public release page alongside bilingual download and security instructions. Leave Mac versions unchanged.
2. Review [bundled dependencies](../windows/build/notices/Components.txt) and their distribution terms, especially the exact Windows Platform-Tools ZIP pinned in [package.py](../windows/build/package.py). Keep upstream signatures and original notices. Run the [Windows offline checks](../windows/README.md) and both release test suites before merging to `main`.

   ```sh
   python3 -B scripts/rehearse_macos.py --check-source
   python3 -B -m unittest discover -s scripts -p 'ci*release_tests.py'
   python3 -B scripts/windows_release.py version
   ```

3. Once the workflow is on the default branch, select **Actions → Windows release → Run workflow → main**. This read-only run creates no tag or Release. The [Windows 2022 runner](https://github.com/actions/runner-images/blob/main/images/windows/Windows2022-Readme.md) uses VS 2022 x64, .NET, NSIS and 7-Zip. It runs the offline suites, verifies the two packages, checks that ClickAPK's own binaries are unsigned, and smoke-tests the extracted shell extension without registering it.
4. Download `candidate-<attempt>` from the successful run summary. The artifact is retained for up to seven days and may be downloaded by signed-in readers of the public repository. It contains only the versioned installer, portable ZIP and `SHA256SUMS.txt`. The separate local test kit and its hash are excluded.
5. Extract the candidate and compare all three hashes with the summary. On Windows, run `Get-ChildItem -File | Get-FileHash -Algorithm SHA256 | Format-List` in PowerShell. On a Mac, run the following in the extracted folder.

   ```sh
   shasum -a 256 SHA256SUMS.txt
   shasum -a 256 -c SHA256SUMS.txt
   ```

6. Complete [desktop and device acceptance](../windows/tests/验收说明.txt) on Windows 10 22H2 and 11 x64 using those files and the test tools from the same commit. Windows may display SmartScreen or unknown-publisher warnings. Keep system protections enabled.

### Publish the Windows prerelease

Use the exact commands in the successful run summary after acceptance. The annotated tag (for example, `v1.0.0-windows`) records the reviewed commit, `Rehearsal` run ID and `SHA256SUMS` digest of the two-file manifest. A lightweight tag or GitHub's “Create new tag” button omits that information. The existing `v*` tag protections and `release` environment cover both platforms.

Pushing the tag triggers publication. First a read-only job checks the tag, its presence in `main` history, version and Windows rehearsal. The publishing job fetches the same candidate, repeats the checks and matches the manifest to the tag. It uploads missing files to a matching draft and verifies their server-side hashes and sizes before publishing as **Pre-release**. Confirm the three files on the [Releases page](https://github.com/clearway-apps/ClickAPK/releases).

If the run fails, retry the unchanged tag while its reviewed artifact is available. A completed publication is a no-op on retry. Resolve conflicts in a draft before retrying. If the candidate expired before tagging, repeat the rehearsal and review. If it expired after tagging, bump the Windows version and repeat the process. Never move a published tag.

## macOS

The first publication does not require an existing Release. The app uses ad hoc signing and has no Apple notarization. macOS may block first launch. Follow [Apple’s safety guidance](https://support.apple.com/en-us/102445) and keep system protections enabled.

### Preflight the source

- Keep the repository root at the ClickAPK project. Inspect the exact files being published, including screenshots and package fixtures. Do not include sibling projects, certificates, SDK archives, signing keys, or build output.
- Check the ClickAPK name, the Android robot attribution and the [Android brand guidelines](https://developer.android.com/distribute/marketing-tools/brand-guidelines) when preparing the app icon and screenshots.
- Review [third-party notices](../THIRD_PARTY_NOTICES.md) and the distribution terms for the specific bundled adb archive. Preserve the original signed universal executable and its upstream notice.
- When updating [adb.lock](../macos/scripts/adb.lock), confirm the Mac ZIP against Google's SDK repository metadata. Update all three SHA-256 digests together. Review the notice again, check both architectures, and run a new rehearsal.

### Rehearse both architectures locally

Run these from the Git root on a Mac with Swift, Python 3.9+ and the pinned macOS Platform-Tools ZIP in `macos/.deps/`. For another location set `CLICKAPK_ADB_ARCHIVE` to the ZIP file. The first command also works without the SDK archive.

```sh
python3 -B scripts/rehearse_macos.py --check-source
python3 -B scripts/rehearse_macos.py
```

The file check includes tracked and non-ignored untracked files, using their current working copies. It checks the three shared fixtures, common local paths, key material and generated files. Review the exact file list, binary content and Git history separately. The check cannot detect every secret.

The full command works offline. It copies that file set to a fresh directory, runs release tests and the Swift suite, builds both architectures with ad hoc signatures and verifies both mounted images. A missing or mismatched ADB archive stops the run. It leaves a new folder in `dist/rehearsals/` only on success. Review `build.txt` and the local source ZIP there, then run these commands from that folder.

```sh
shasum -a 256 -c SOURCE-SHA256SUMS
(cd candidate && shasum -a 256 -c SHA256SUMS)
```

Only `candidate/` contains the two DMGs and their manifest. The local ZIP is for source inspection. This command does not modify the Git index, install the app, register extensions, create a tag or contact GitHub. For Windows, run [the separate tests](../windows/README.md). Record hardware results in the [Mac acceptance checklist](MACOS_ACCEPTANCE.md). A local cross-build leaves native testing on the other architecture pending.

### Check a local build

Run these commands from the repository root on a Mac. The [packager](../macos/scripts/package_dmg.sh) verifies the DMG and writes it to `dist/release/` at the repository root. To repeat the checks on that image, use the [verifier](../macos/scripts/verify_release.sh) with the same version and architecture.

```sh
swift run --package-path macos ClickAPKTestRunner
python3 -B scripts/ci_release_tests.py
version="$(python3 -B scripts/release_ci.py version)"
arch="$(uname -m)"
./macos/scripts/package_dmg.sh --output-dir dist/release
./macos/scripts/verify_release.sh "dist/release/ClickAPK-$version-macos-$arch.dmg" "$arch" "$version"
```

Local release tests use temporary files and mocked GitHub calls. Only the reviewed Actions candidate is eligible for promotion.

### Rehearse without publishing

1. On **Actions → macOS release → Run workflow**, choose `main`. The workflow must already exist on the default branch. Other branches and forks cannot use this path to publish.
2. The workflow runs source checks, then builds on native Apple silicon and Intel runners. Each runner checks its architecture and verifies its DMG. The final job creates `candidate-<attempt>` with both DMGs and `SHA256SUMS`. The requested retention is seven days for the candidate and one day for intermediate images. Repository policy may shorten it.
3. Open the successful run summary. Download the **candidate** archive, extract it and run the following commands in that directory. Compare the first digest with the summary. Both DMG checks must pass.

   ```sh
   shasum -a 256 SHA256SUMS
   shasum -a 256 -c SHA256SUMS
   ```

4. Complete a separate [acceptance record](MACOS_ACCEPTANCE.md) for each reviewed image on a matching Mac. Check the [ADB pin](../macos/scripts/adb.lock) and bundled notices before distribution.

**Stop here for a rehearsal.** A public repository’s [workflow artifacts](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/download-workflow-artifacts) are accessible to signed-in readers. Never package confidential material. A rehearsal with only `## [Unreleased]` notes displays no tag commands.

### Publish the reviewed candidate

**First release (v1.2.0, build 3).** Only the Apple silicon DMG from
[run 52449531614](https://github.com/clearway-apps/ClickAPK/actions/runs/52449531614)
is distributed. Its build commit is `948f812d4ba06d6dcccc87838566c0f91b325637`.
The tag points to the direct child that updates only the release script, tests
and documentation. The publisher verifies that relationship, the original
two-image manifest and the single-image release manifest. The annotated tag's
`SHA256SUMS` field identifies the latter. The dual-image tagging instructions
in the original rehearsal summary do not apply to this release.

**Subsequent releases** follow the standard two-architecture process below.

1. Before the final rehearsal, commit a strict `X.Y.Z` version and a positive integer build in all three [Info plists](../macos/Resources). Both must exceed the pre-GitHub distribution **1.1.0 (build 2)** and any later stable release. For 1.1.0 keep changes under `[Unreleased]` for rehearsal only. Add a nonempty `## [X.Y.Z]` or `## [X.Y.Z] - YYYY-MM-DD` section to the [changelog](../CHANGELOG.md) for the new version, above earlier versions. Its body becomes the public release notes.
2. Merge the reviewed changes and **repeat the rehearsal on that commit**. Test the resulting candidate. If any input changes, rehearse and review the new commit again.
3. Verify that your local `origin` points to `clearway-apps/ClickAPK`. Only when ready to publish, use the exact commands from the successful run summary. They bind the annotated tag to the reviewed commit, the `Rehearsal` run ID and the digest of `SHA256SUMS`. The tag push authorizes publication. Push it from a maintainer account. A push by another workflow using [GITHUB_TOKEN](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/trigger-a-workflow) will normally not trigger the tag workflow.
4. Watch the tag run. The read-only check verifies the annotated tag, membership in `main` history, version and successful manual run. The serialized publishing job repeats the checks, downloads the candidate and validates its manifest against the tag. It only uploads missing assets to the matching draft. GitHub must report the expected names, sizes and SHA-256 digests before a single update publishes the draft as Latest.
5. Check [Latest](https://github.com/clearway-apps/ClickAPK/releases/latest) and verify both DMGs and `SHA256SUMS` are available. Confirm the previous app version opens the new release page when an update is available.

### Recover safely

| Situation | Action |
| --- | --- |
| Rehearsal failed or expired before tagging | Start a new manual run or rerun **all** jobs. Each attempt has its own artifacts. Test both images again and use only the new summary. |
| Tag run stopped before publication | Keep the tag unchanged. Check the run ID, commit and hashes. Rerun the tag workflow for transient failures while the reviewed candidate remains valid. Only an unchanged draft with matching title, release notes, prerelease flag and assets can resume. Moving a tag does not authorize publication. |
| Incorrect or incomplete draft asset | Keep the draft unpublished. Review its tag, asset list and checksums. An authorized maintainer can remove a confirmed bad asset from the draft and retry. The workflow never overwrites conflicts. |
| Candidate expired or changed after tagging | Prepare a higher version and build, then rehearse again. Do not retarget the old tag or promote an unreviewed rebuild. |
| Publication timed out or Latest is incorrect | Check the release and its assets before retrying. A retry of an identical published version leaves Latest untouched. Resolve an incorrect Latest marker in GitHub after checking the intended version. |
| A published build has a defect | Mark the last known good release as Latest if needed. Publish the fix under a higher version and build. This does not downgrade installed apps. |
