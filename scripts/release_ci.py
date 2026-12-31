"""Validate and promote a reviewed ClickAPK rehearsal. Python 3.9+, no dependencies."""

import hashlib
import json
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path

REPO = "clearway-apps/ClickAPK"
TELEGRAM_CHAT = "https://t.me/clickapk_chat"
WORKFLOW = ".github/workflows/release.yml"
DIR = Path("dist/candidate")
RESOURCES = Path("macos/Resources")
PLISTS = ("Info.plist", "PreviewExtension-Info.plist", "ThumbnailExtension-Info.plist")
VERSION = r"(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}"
HEX = r"[0-9a-f]{64}"
SUMS = "SHA256SUMS"
# Both desktop clients bound the amount of data downloaded automatically.
MAX_PACKAGE_BYTES = 256 * 1024 * 1024
MAX_SUMS_BYTES = 64 * 1024
# Builds distributed before GitHub Releases are absent from the GitHub API.
PRE_GITHUB_VERSION = "1.1.0"
PRE_GITHUB_BUILD = 2

# The first public release uses just the Apple silicon image from this
# verified two-image rehearsal. New releases include all four packages.
ARM_ONLY = "1.2.0"
ARM_SOURCE = "948f812d4ba06d6dcccc87838566c0f91b325637"
ARM_RUN = "52449531614"
ARM_CANDIDATE_SUMS = "7badf652e629241383829a25d9f3813ddbebb02f1e56b2e4bf65c656adf27ff8"
ARM_RELEASE_SUMS = "ee092757ec992f8225041bbc0ac3df0bd9378a81255110fe674a8d36c3d48334"


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def number(version):
    return tuple(map(int, version.split(".")))


def metadata(*, allow_unreleased=False):
    plists = [plistlib.loads((RESOURCES / name).read_bytes()) for name in PLISTS]
    bundles = {(p["CFBundleShortVersionString"], p["CFBundleVersion"]) for p in plists}
    require(len(bundles) == 1, "The app and both extension versions/builds must agree")
    version, build = bundles.pop()
    require(re.fullmatch(VERSION, version), "Expected X.Y.Z in Info.plist")
    require(re.fullmatch("[1-9][0-9]*", build), "Expected a positive integer build")
    notes = changelog(Path("CHANGELOG.md"), version, allow_unreleased=allow_unreleased)
    if notes is not None:
        require(number(version) > number(PRE_GITHUB_VERSION) and int(build) > PRE_GITHUB_BUILD,
                f"Public releases must exceed {PRE_GITHUB_VERSION} (build {PRE_GITHUB_BUILD}). "
                "For a local rehearsal keep the changes under [Unreleased].")
    return version, int(build), notes


def changelog(path, version, *, allow_unreleased=False):
    sections = re.split(r"^##[ \t]+(.+)$", path.read_text(encoding="utf-8"),
                        flags=re.MULTILINE)
    sections = [(title.strip(), body.strip()) for title, body in zip(sections[1::2], sections[2::2])]
    versions = []
    for title, body in sections:
        match = re.fullmatch(rf"\[({VERSION})\](?: - [0-9]{{4}}-[0-9]{{2}}-[0-9]{{2}})?", title.strip())
        if match:
            versions.append((match[1], body))
    for (newer, _), (older, _) in zip(versions, versions[1:]):
        require(number(newer) > number(older), "Changelog versions must strictly decrease")
    if allow_unreleased and sections and sections[0][0] == "[Unreleased]" and sections[0][1]:
        if not versions or number(version) > number(versions[0][0]):
            return None
    require(versions and versions[0][0] == version and versions[0][1],
            f"The first versioned {path} section must match the app and contain release notes")
    return versions[0][1]


def release_metadata(*, allow_unreleased=False):
    version, build, mac = metadata(allow_unreleased=allow_unreleased)
    desktop = ET.parse("windows/src/Desktop/Desktop.csproj")
    require(desktop.findtext(".//Version", "").strip() == version,
            "Desktop.csproj and all three macOS plists must have the same X.Y.Z version")
    identity = ET.parse("windows/src/Desktop/app.manifest").find("{*}assemblyIdentity")
    require(identity is not None and identity.get("version") == version + ".0",
            "The Windows application manifest must match the release version")
    windows = changelog(Path("windows/CHANGELOG.md"), version, allow_unreleased=allow_unreleased)
    notes = f"### macOS · Build {build}\n\n{mac}\n\n### Windows x64\n\n{windows}" if mac and windows else None
    return version, build, notes


def windows_files(version):
    return [f"ClickAPK-{version}-windows-x64-{suffix}" for suffix in ("setup.exe", "portable.zip")]


def stage_windows(version, source=Path("dist/windows"), stage=Path("dist/windows-stage")):
    # The local manifest also lists an internal test kit. Copy only the two public files.
    lines = (source / "SHA256SUMS.txt").read_text(encoding="ascii").splitlines()
    stage.mkdir(parents=True)
    local_files = ("ClickAPK-Setup-x64.exe", "ClickAPK-Portable-x64.zip")
    for name, published in zip(local_files, windows_files(version)):
        path = source / name
        require(path.is_file() and not path.is_symlink(), f"Expected a regular file: {name}")
        shutil.copyfile(path, stage / published)
        require(lines.count(f"{digest(stage / published)}  {name}") == 1, f"Checksum mismatch for {name}")


def images(version):
    return [f"ClickAPK-{version}-macos-{arch}.dmg" for arch in ("arm64", "x86_64")]


def packages(version):
    return images(version) if version == ARM_ONLY else images(version) + windows_files(version)


def release_files(version):
    if version == ARM_ONLY:
        return [f"ClickAPK-{version}-macos-arm64.dmg"]
    return packages(version)


def digest(path):
    sha = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            sha.update(chunk)
    return sha.hexdigest()


def checksums(hashes):
    return "".join(f"{value}  {name}\n" for name, value in sorted(hashes.items())).encode("ascii")


def candidate(version, assemble=False):
    return check_candidate(DIR, packages(version), SUMS, assemble=assemble)


def check_candidate(directory, files, sums, *, assemble=False):
    expected = set(files)
    if not assemble:
        expected.add(sums)
    require({p.name for p in directory.iterdir()} == expected, "Missing or unexpected candidate files")
    for path in directory.iterdir():
        limit = MAX_SUMS_BYTES if path.name == sums else MAX_PACKAGE_BYTES
        require(path.is_file() and not path.is_symlink() and 0 < path.stat().st_size <= limit,
                f"Expected a regular file of 1 to {limit} bytes for the updater: {path.name}")
    hashes = {name: digest(directory / name) for name in files}
    manifest = checksums(hashes)
    require(len(manifest) <= MAX_SUMS_BYTES, "Checksum file exceeds the updater limit")
    if assemble:
        (directory / sums).write_bytes(manifest)
    else:
        require((directory / sums).read_bytes() == manifest, f"File checksums do not match {sums}")
    hashes[sums] = hashlib.sha256(manifest).hexdigest()
    return hashes


def summary(version, notes):
    sha = os.environ["GITHUB_SHA"]
    run = os.environ["GITHUB_RUN_ID"]
    checksum = candidate(version)[SUMS]
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as out:
        if version == ARM_ONLY:
            print(f"## ClickAPK {version} · rehearsal only\n\n"
                  f"[Candidate]({os.environ['CANDIDATE_URL']}) · {SUMS} digest `{checksum}`\n\n"
                  f"The ARM64 release is pinned to rehearsal {ARM_RUN}. Do not tag a replacement.", file=out)
            return
        if notes is None:
            print(f"""## ClickAPK {version} • rehearsal only

[Download the candidate]({os.environ['CANDIDATE_URL']}). The SHA256SUMS digest is `{checksum}`.

Do not tag this build. Choose a version and build above {PRE_GITHUB_VERSION} ({PRE_GITHUB_BUILD})
and all later stable releases. Update both platforms and their changelogs and repeat the rehearsal on the reviewed commit.""", file=out)
            return
        print(f"""## ClickAPK {version} rehearsal

[Download both disk images, the Windows installer, portable ZIP and SHA256SUMS]({os.environ['CANDIDATE_URL']}). No tag or release was created.

Check the manifest digest below, run `shasum -a 256 -c SHA256SUMS` in the extracted folder,
and test all four packages. **Only after approval**, use a local checkout of {REPO} with the reviewed commit.

```sh
git fetch origin main
git tag -a v{version} {sha} -m 'Rehearsal: {run}' -m 'SHA256SUMS: {checksum}'
git push origin refs/tags/v{version}
```""", file=out)


def git(*args):
    return subprocess.check_output(["git", *args], text=True).strip()


def api(endpoint, *, data=None, method="GET", paginate=False):
    command = ["gh", "api", f"repos/{REPO}/{endpoint}", "--method", method]
    if paginate:
        command += ["--paginate", "--slurp"]
    if data is not None:
        command += ["--input", "-"]
    result = subprocess.check_output(command, input=json.dumps(data) if data else None, text=True)
    return json.loads(result)


def annotation(text):
    fields = {}
    for key, pattern in (("Rehearsal", "[1-9][0-9]*"), (SUMS, HEX)):
        values = re.findall(rf"^{key}: (.*)$", text, re.MULTILINE)
        require(len(values) == 1 and re.fullmatch(pattern, values[0]), f"Invalid tag field {key}")
        fields[key] = values[0]
    return fields["Rehearsal"], fields[SUMS]


def source(tag):
    require(os.environ.get("GITHUB_ACTIONS") == "true" and
            os.environ.get("GITHUB_REPOSITORY") == REPO and
            os.environ.get("GITHUB_EVENT_NAME") == "push" and
            os.environ.get("GITHUB_REF") == f"refs/tags/{tag}",
            "Only an official tag push matching the app version can publish")
    ref = f"refs/tags/{tag}"
    sha = git("rev-parse", "HEAD")
    obj = api(f"git/ref/tags/{tag}")["object"]
    require(obj["type"] == "tag" and obj["sha"] == git("rev-parse", ref),
            "Expected the original annotated tag, still present on GitHub")
    require(os.environ["GITHUB_SHA"] in (sha, obj["sha"]), "Push SHA mismatch")
    git("merge-base", "--is-ancestor", sha, "refs/remotes/origin/main")
    record = api(f"git/tags/{obj['sha']}")
    require(record["tag"] == tag and record["object"]["type"] == "commit" and
            record["object"]["sha"] == sha, "Tag must identify the reviewed main commit directly")
    return (sha, *annotation(record["message"]))


def rehearsal(run_id, sha, *, workflow=WORKFLOW):
    route = f"actions/runs/{run_id}"
    run = api(route)
    require(run["event"] == "workflow_dispatch" and run["path"] == workflow and
            run["head_repository"]["full_name"] == REPO and run["head_branch"] == "main" and
            run["head_sha"] == sha and run["status"] == "completed" and run["conclusion"] == "success",
            "Expected a successful manual release rehearsal from main at the tagged commit")
    name = f"candidate-{int(run['run_attempt'])}"
    artifacts = api(f"{route}/artifacts?name={name}")["artifacts"]
    require(len(artifacts) == 1 and artifacts[0]["name"] == name and not artifacts[0]["expired"],
            "Expected one unexpired candidate from the successful attempt")
    return name


def build_commit(version, build, sha, run_id, expected):
    if version != ARM_ONLY:
        return sha
    # Only the direct release-metadata commit may reuse the first build.
    # No changes to app code, CI workflows, packaging or notices are allowed.
    require(build == 3 and run_id == ARM_RUN and expected == ARM_RELEASE_SUMS,
            "Expected the approved 1.2.0 arm64 release")
    require(git("show", "-s", "--format=%P", sha) == ARM_SOURCE,
            "Release must directly follow the rehearsed commit")
    changed = set(git("diff", "--no-renames", "--name-only", ARM_SOURCE, sha, "--").splitlines())
    require(changed <= {"README.md", "README_zh_CN.md", "docs/RELEASING.md",
                        "scripts/release_ci.py", "scripts/ci_release_tests.py"},
            "Changes outside release metadata require a fresh build")
    return ARM_SOURCE


def remote_files(release, version, expected, *, complete=True):
    return check_remote(release, release_files(version), SUMS, expected, complete=complete)


def check_remote(release, files, sums, expected, *, complete=True):
    assets = release["assets"]
    hashes = {}
    for asset in assets:
        name = asset["name"]
        value = asset.get("digest") or ""
        require(name in [*files, sums] and name not in hashes and asset["state"] == "uploaded"
                and asset["size"] > 0 and re.fullmatch(f"sha256:{HEX}", value),
                "Unexpected or incomplete asset in the release")
        hashes[name] = value.split(":")[1]
    if complete:
        require(set(hashes) == {*files, sums}, "Release is incomplete")
        manifest_hash = hashes.pop(sums)
        require(manifest_hash == expected == hashlib.sha256(checksums(hashes)).hexdigest(),
                "Remote checksums do not match the reviewed release")
    return hashes


def previous_build(version):
    # Tags created before the platform split still store Info.plist at the root.
    ref = f"refs/tags/v{version}"
    path = (RESOURCES / "Info.plist").as_posix()
    if not git("ls-tree", "--name-only", ref, "--", path):
        path = "Resources/Info.plist"
    plist = subprocess.check_output(["git", "show", f"{ref}:{path}"])
    return int(plistlib.loads(plist)["CFBundleVersion"])


def current(version, build, expected):
    releases = [r for page in api("releases?per_page=100", paginate=True) for r in page]
    matches = [r for r in releases if r["tag_name"] == f"v{version}"]
    require(len(matches) <= 1, "More than one release matches the tag")
    release = matches[0] if matches else None
    if release and not release["draft"]:
        require(not release["prerelease"], "Refusing to overwrite a prerelease")
        remote_files(release, version, expected)
        print("This exact version was published already. Latest was left untouched.")
        return release
    for item in releases:
        legacy = re.fullmatch(rf"v({VERSION})-windows", item["tag_name"])
        if legacy and not item["draft"]:
            require(number(version) > number(legacy[1]), "Increase the Windows version")
    prior = [r["tag_name"][1:] for r in releases if not r["draft"] and not r["prerelease"]
             and re.fullmatch("v" + VERSION, r["tag_name"])]
    if prior:
        last = max(prior, key=number)
        require(number(version) > number(last), "Refusing to publish an older version")
        require(build > previous_build(last), "Increase CFBundleVersion")
    return release


def release_notes(version, changes):
    source_url = f"https://github.com/{REPO}/tree/v{version}"
    chinese_url = f"https://github.com/{REPO}/blob/v{version}/README_zh_CN.md#下载"
    if version == ARM_ONLY:
        image = release_files(version)[0]
        return f"""Apple silicon (ARM64) only · macOS 13 or later · Build 3

{changes}

### Download and install

1. Download [`{image}`](https://github.com/{REPO}/releases/download/v{version}/{image}) and [`{SUMS}`](https://github.com/{REPO}/releases/download/v{version}/{SUMS}).
2. Run `shasum -a 256 -c {SUMS}` in the folder containing both files. Continue only if the check passes.
3. Open the DMG and drag ClickAPK to Applications. The app includes ADB.

This ad hoc build is **not notarized**. macOS may block the first launch. Read [Apple’s guidance](https://support.apple.com/en-us/102445) before opening it.

[English guide]({source_url}#download) · [简体中文]({chinese_url}) · [Build source](https://github.com/{REPO}/tree/{ARM_SOURCE}) · [GitHub Actions](https://github.com/{REPO}/actions/runs/{ARM_RUN})"""
    download = f"https://github.com/{REPO}/releases/download/v{version}"
    arm, intel = images(version)
    setup, portable = windows_files(version)
    return f"""{changes}

### 下载与安装 / Download and install

| 平台 / Platform | 下载 / Download |
| --- | --- |
| macOS 13+ · Apple 芯片 / Apple silicon | [`{arm}`]({download}/{arm}) |
| macOS 13+ · Intel | [`{intel}`]({download}/{intel}) |
| Windows 10 22H2 / 11 · x64 安装版 / Installer | [`{setup}`]({download}/{setup}) |
| Windows 10 22H2 / 11 · x64 便携版 / Portable | [`{portable}`]({download}/{portable}) |

请对照 [`{SUMS}`]({download}/{SUMS}) 核对所选文件的 SHA-256。Mac 版未经公证，Windows 版未签名，请保持系统安全保护开启。

Verify the file you downloaded against [`{SUMS}`]({download}/{SUMS}) using `shasum -a 256` on macOS or `Get-FileHash -Algorithm SHA256` in PowerShell. Mac builds are **not notarized**. **Unsigned** Windows builds may trigger a system warning. Keep system protections enabled.

[English guide]({source_url}#download) · [简体中文]({chinese_url}) · [macOS]({source_url}/macos) · [Windows]({source_url}/windows) · [Telegram chat]({TELEGRAM_CHAT})"""


def publish(version, notes, release, hashes, *, directory=DIR):
    publish_verified(f"v{version}", f"ClickAPK {version}", release_notes(version, notes),
                     release, directory, hashes, SUMS, prerelease=False)


def publish_verified(tag, name, notes, release, directory, hashes, sums, *, prerelease):
    files = set(hashes) - {sums}

    def matches_draft(item):
        return (item["draft"] and item["prerelease"] == prerelease and item["tag_name"] == tag
                and item["name"] == name and (item.get("body") or "").splitlines() == notes.splitlines())

    if release is None:
        release = api("releases", method="POST", data={
            "draft": True, "tag_name": tag, "name": name, "body": notes, "prerelease": prerelease,
        })
    require(matches_draft(release), "Conflicting release draft. Review the tag, title, notes and prerelease flag")
    existing = check_remote(release, files, sums, hashes[sums], complete=False)
    for asset_name, value in existing.items():
        require(hashes[asset_name] == value, "Conflicting draft asset. Review the draft before retrying")
    missing = [str(directory / name) for name in hashes if name not in existing]
    if missing:
        subprocess.run(["gh", "release", "upload", tag, *missing, "--repo", REPO], check=True)
    endpoint = f"releases/{release['id']}"
    staged = api(endpoint)
    require(matches_draft(staged), "Draft changed during upload")
    check_remote(staged, files, sums, hashes[sums])
    for asset in staged["assets"]:
        require(asset["size"] == (directory / asset["name"]).stat().st_size, "Asset length mismatch")
    # Visibility changes only after all server-side digests match.
    result = api(endpoint, method="PATCH", data={
        "draft": False, "prerelease": prerelease, "make_latest": "false" if prerelease else "true", "body": notes,
    })
    require(not result["draft"] and result["prerelease"] == prerelease and result["tag_name"] == tag,
            "Check the publication status")
    check_remote(result, files, sums, hashes[sums])
    if not prerelease:
        require(api("releases/latest")["id"] == result["id"], "Published, but check the Latest pointer")
    print(result["html_url"])


def promote(command, version, build, notes):
    require(command in ("plan", "publish") and notes, "Only versioned releases can be promoted")
    sha, run_id, expected = source(f"v{version}")
    built_at = build_commit(version, build, sha, run_id, expected)
    release = current(version, build, expected)
    if release and not release["draft"]:
        return
    name = rehearsal(run_id, built_at)
    if command == "plan":
        with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as out:
            print(f"run_id={run_id}\ncandidate={name}", file=out)
    else:
        hashes = candidate(version)
        if version == ARM_ONLY:
            require(hashes[SUMS] == ARM_CANDIDATE_SUMS, "Unexpected 1.2.0 rehearsal manifest")
            # Preserve the downloaded candidate and verify the separate release
            # files before creating any draft. Never pass an Intel path to gh.
            with tempfile.TemporaryDirectory() as tmp:
                directory = Path(tmp)
                image, = release_files(version)
                shutil.copyfile(DIR / image, directory / image)
                selected = {image: digest(directory / image)}
                (directory / SUMS).write_bytes(checksums(selected))
                selected[SUMS] = digest(directory / SUMS)
                require(selected[image] == hashes[image] and selected[SUMS] == expected,
                        "ARM64 release differs from the approved tag")
                publish(version, notes, release, selected, directory=directory)
            return
        require(hashes[SUMS] == expected, "Candidate differs from the approved tag")
        publish(version, notes, release, hashes)


if __name__ == "__main__":
    command = sys.argv[1]
    metadata_values = release_metadata(allow_unreleased=command in ("version", "stage-windows", "assemble", "summary"))
    if command == "version":
        print(metadata_values[0])
    elif command == "stage-windows":
        stage_windows(metadata_values[0])
    elif command == "assemble":
        candidate(metadata_values[0], assemble=True)
    elif command == "summary":
        summary(metadata_values[0], metadata_values[2])
    elif command in ("plan", "publish"):
        promote(command, *metadata_values)
    else:
        raise SystemExit("Expected version, stage-windows, assemble, summary, plan or publish")
