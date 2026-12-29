"""Prepare and promote the unsigned Windows x64 prerelease, independently of macOS."""

import argparse
import os
from pathlib import Path
import re
import shutil
import xml.etree.ElementTree as ET

import release_ci as ci

WORKFLOW = ".github/workflows/windows-release.yml"
DIST = Path("dist/windows")
DIR = Path("dist/windows-candidate")
SUMS = "SHA256SUMS.txt"
LOCAL_FILES = ("ClickAPK-Setup-x64.exe", "ClickAPK-Portable-x64.zip")


def metadata():
    version = ET.parse("windows/src/Desktop/Desktop.csproj").findtext(".//Version", "").strip()
    ci.require(re.fullmatch(ci.VERSION, version), "Expected X.Y.Z in Desktop.csproj")
    return version, ci.changelog(Path("windows/CHANGELOG.md"), version)


def tag(version):
    return f"v{version}-windows"


def files(version):
    return [f"ClickAPK-{version}-windows-x64-{suffix}" for suffix in ("setup.exe", "portable.zip")]


def assemble(version):
    # The packager's manifest also covers an internal test kit. Never upload that
    # directory. Build a separate, versioned allowlist with a portable LF manifest.
    lines = (DIST / SUMS).read_text(encoding="ascii").splitlines()
    DIR.mkdir(parents=True)
    for source, target in zip(LOCAL_FILES, files(version)):
        path = DIST / source
        ci.require(path.is_file() and not path.is_symlink(), f"Expected a regular file: {source}")
        shutil.copyfile(path, DIR / target)
        ci.require(f"{ci.digest(DIR / target)}  {source}" in lines, f"Checksum mismatch for {source}")
    return ci.check_candidate(DIR, files(version), SUMS, assemble=True)


def candidate(version):
    return ci.check_candidate(DIR, files(version), SUMS)


def summary(version):
    sha, run_id = os.environ["GITHUB_SHA"], os.environ["GITHUB_RUN_ID"]
    hashes = candidate(version)
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as out:
        print(f"""## ClickAPK {version} for Windows x64 · unsigned rehearsal

[Download the candidate]({os.environ['CANDIDATE_URL']}) and extract it. No release was created.
Compare both files with `{SUMS}` and check its SHA-256 against the digest below.

```text
{ci.checksums(hashes).decode('ascii').strip()}
```

Test both builds on Windows 10 and 11. To publish the reviewed files as a **prerelease**,
run these commands in a checkout of {ci.REPO} after acceptance.

```sh
git fetch origin main
git tag -a {tag(version)} {sha} -m 'Rehearsal: {run_id}' -m 'SHA256SUMS: {hashes[SUMS]}'
git push origin refs/tags/{tag(version)}
```""", file=out)


def release_notes(version, changes):
    setup, portable = files(version)
    base = f"https://github.com/{ci.REPO}"
    download = f"{base}/releases/download/{tag(version)}"
    return f"""**Windows 10 22H2 / Windows 11 · x64 · 测试版 / Prerelease**

{changes}

### 下载与校验 / Download and verify

- [安装版 / Installer]({download}/{setup}) · 当前用户安装，支持资源管理器预览。Includes File Explorer integration.
- [便携版 / Portable ZIP]({download}/{portable}) · 完整解压后运行 `ClickAPK.exe`。Extract the entire ZIP before launch.
- [SHA-256]({download}/{SUMS}) · 在下载目录运行以下命令，核对所下载文件的哈希值。Compare the hash of your download with `{SUMS}`.

```powershell
Get-FileHash -Algorithm SHA256 .\\ClickAPK-{version}-windows-x64-* | Format-List
```

**未签名。** Windows 可能提示发布者未知或显示 SmartScreen 警告。请确认下载来源，保持系统安全保护开启。校验值不一致时请勿运行。

**Unsigned build.** Windows may show an unknown publisher or SmartScreen warning. Verify the source, keep security protections enabled and stop if the checksum differs.

[使用说明 / Windows guide]({base}/tree/{tag(version)}/windows) · [Telegram 交流群 / Chat]({ci.TELEGRAM_CHAT})"""


def current(version, expected):
    releases = [r for page in ci.api("releases?per_page=100", paginate=True) for r in page]
    matches = [r for r in releases if r["tag_name"] == tag(version)]
    ci.require(len(matches) <= 1, "Duplicate Windows release")
    release = matches[0] if matches else None
    if release and not release["draft"]:
        ci.require(release["prerelease"], "Expected a Windows prerelease")
        ci.check_remote(release, files(version), SUMS, expected)
        return release
    for item in releases:
        match = re.fullmatch(rf"v({ci.VERSION})-windows", item["tag_name"])
        if match and not item["draft"]:
            ci.require(ci.number(version) > ci.number(match[1]), "Increase the Windows version")
    return release


def promote(command, version, notes):
    ci.require(command in ("plan", "publish") and notes, "Missing Windows release notes")
    sha, run_id, expected = ci.source(tag(version))
    release = current(version, expected)
    if release and not release["draft"]:
        print("This Windows prerelease has already been published.")
        return
    name = ci.rehearsal(run_id, sha, workflow=WORKFLOW)
    if command == "plan":
        with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as out:
            print(f"run_id={run_id}\ncandidate={name}", file=out)
        return
    hashes = candidate(version)
    ci.require(hashes[SUMS] == expected, "Windows candidate differs from the reviewed tag")
    ci.publish_verified(tag(version), f"ClickAPK {version} for Windows (x64)",
                        release_notes(version, notes), release, DIR, hashes, SUMS, prerelease=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["version", "assemble", "summary", "plan", "publish"])
    command = parser.parse_args().command
    version, notes = metadata()
    if command == "version":
        print(version)
    elif command == "assemble":
        print(ci.checksums(assemble(version)).decode("ascii"), end="")
    elif command == "summary":
        summary(version)
    else:
        promote(command, version, notes)
