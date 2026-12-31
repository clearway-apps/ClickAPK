"""Review the proposed source tree or build both macOS images offline. Never promotes a release."""

import argparse
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile

import release_ci as ci

ROOT = Path(__file__).resolve().parents[1]
FIXTURES = {Path("windows/tests/Packages/Fixtures") / f"fixture.{ext}"
            for ext in ("apk", "apks", "xapk")}
PRIVATE = re.compile(
    rb"-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----|(?:gh[pousr]_|github_pat_)[a-zA-Z0-9_]{30,}"
    rb"|(?:/(?:Users|home)/|[A-Za-z]:\\Users\\)[^/\\\s]+[/\\]"
)


def check_file(path):
    name = path.name.lower()
    ci.require(path.is_file() and not path.is_symlink() and path.resolve() == Path.cwd() / path,
               f"Expected an ordinary source file: {path}")
    blocked = {".build", ".deps", ".swiftpm", ".vs", "bin", "obj", "out", "dist", "xcuserdata",
               "__pycache__", "signing"}
    ci.require(not any(part.lower() in blocked or part.lower().endswith((".app", ".dsym"))
                       for part in path.parts), f"Generated or private directory: {path}")
    ci.require(name not in {"adb", "adbkey", "adbkey.pub", "local.properties", "key.properties",
                            ".ds_store", ".netrc", ".npmrc", "id_rsa", "id_ed25519"}
               and not (name.startswith(".env") and name != ".env.example")
               and not name.endswith((".key", ".jks", ".p12", ".p8", ".pem", ".cer", ".der", ".pfx",
                                      ".keystore", ".keychain", ".keychain-db", ".provisionprofile",
                                      ".mobileprovision", ".exe", ".dll", ".dmg", ".zip", ".log"))
               and (path in FIXTURES or not name.endswith((".apk", ".apks", ".xapk"))),
               f"Review unexpected archive, local file or signing material: {path}")
    ci.require(not PRIVATE.search(path.read_bytes()), f"Possible credential or personal path: {path}")


def source_files():
    ci.require(Path(ci.git("rev-parse", "--show-toplevel")).resolve() == ROOT,
               "ClickAPK must be the Git root")
    # Include untracked files for an initial review before the very first commit.
    raw = subprocess.check_output(["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard"])
    files = sorted({Path(os.fsdecode(name)) for name in raw.split(b"\0") if name})
    required = FIXTURES | {Path(name) for name in ("LICENSE", "THIRD_PARTY_NOTICES.md", "README.md",
                           "README_zh_CN.md", "macos/Package.swift", "windows/ClickAPK.sln",
                           "macos/scripts/adb.lock", ".github/workflows/release.yml", ".github/workflows/ci.yml",
                           "scripts/release_ci.py", "windows/build/package.py",
                           "windows/CHANGELOG.md", "windows/src/Desktop/Desktop.csproj")}
    ci.require(required.issubset(files), f"Missing source files: {sorted(required.difference(files))}")
    for path in files:
        check_file(path)
    print(f"Checked {len(files)} source files, including three shared Android fixtures.", flush=True)
    return files


def rehearse(files):
    lock = Path("macos/scripts/adb.lock").read_text()
    versions = re.findall(rf"^ADB_VERSION=({ci.VERSION})$", lock, re.M)
    digests = re.findall(rf"^ADB_ARCHIVE_SHA256=({ci.HEX})$", lock, re.M)
    ci.require(len(versions) == len(digests) == 1, "Invalid Platform-Tools version or hash in adb.lock")
    adb = versions[0]
    cache = Path(os.getenv("CLICKAPK_CACHE_DIR") or os.getenv("CLICKANDROID_CACHE_DIR") or "macos/.deps")
    archive = Path(os.getenv("CLICKAPK_ADB_ARCHIVE") or os.getenv("CLICKANDROID_ADB_ARCHIVE")
                   or cache / f"platform-tools_r{adb}-darwin.zip").resolve()
    ci.require(archive.is_file(), f"Offline rehearsal needs the pinned Platform-Tools ZIP for {adb}")
    ci.require(ci.digest(archive) == digests[0], "Platform-Tools archive SHA-256 mismatch")
    output = ROOT / "dist" / "rehearsals"
    output.mkdir(parents=True, exist_ok=True)
    env = dict(os.environ, CLICKAPK_ADB_ARCHIVE=str(archive), CLICKAPK_SIGNING_MODE="adhoc")
    env.pop("CLICKAPK_SCRATCH_PATH", None)
    env.pop("CLICKANDROID_SCRATCH_PATH", None)
    with tempfile.TemporaryDirectory(dir=output, prefix=".work-") as temp:
        tree = Path(temp) / "source"
        results = Path(temp) / "results"
        results.mkdir()
        for path in files:
            (tree / path.parent).mkdir(parents=True, exist_ok=True)
            shutil.copy(path, tree / path)
        os.chdir(tree)
        try:
            version, build, _ = ci.metadata(allow_unreleased=True)
            source = results / f"ClickAPK-{version}-source.zip"
            with zipfile.ZipFile(source, "w", zipfile.ZIP_DEFLATED) as bundle:
                for path in files:
                    bundle.write(path, f"ClickAPK-{version}/{path}")
            subprocess.run([sys.executable, "-B", "scripts/ci_release_tests.py"], check=True, env=env)
            subprocess.run(["swift", "run", "--package-path", "macos", "ClickAPKTestRunner"],
                           check=True, env=env)
            subprocess.run(["./macos/scripts/test_updater.sh"], check=True, env=env)
            for arch in ("arm64", "x86_64"):
                subprocess.run(["./macos/scripts/package_dmg.sh", "--arch", arch, "--output-dir", ci.DIR],
                               check=True, env=env)
            hashes = ci.check_candidate(ci.DIR, ci.images(version), ci.SUMS, assemble=True)
            ci.require(ci.check_candidate(ci.DIR, ci.images(version), ci.SUMS) == hashes, "Candidate changed during assembly")
            ci.DIR.rename(results / "candidate")
            (results / "SOURCE-SHA256SUMS").write_bytes(ci.checksums({source.name: ci.digest(source)}))
            (results / "build.txt").write_text(
                f"Local rehearsal only\nClickAPK {version} ({build})\nFiles {len(files)}\n"
                f"Native {os.uname().machine}\nADB {adb}\nSHA256SUMS {hashes[ci.SUMS]}\n"
                + subprocess.check_output(["sw_vers"], text=True)
                + subprocess.check_output(["swift", "--version"], text=True)
                + "macOS SDK " + subprocess.check_output(["xcrun", "--show-sdk-version"], text=True))
        finally:
            os.chdir(ROOT)
        destination = output / f"{version}-{Path(temp).name.removeprefix('.work-')}"
        results.rename(destination)
        print(f"Local review files: {destination}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check-source", action="store_true", help="inspect files without building")
    args = parser.parse_args()
    os.chdir(ROOT)
    try:
        selected = source_files()
        if not args.check_source:
            rehearse(selected)
    except (ValueError, OSError, subprocess.CalledProcessError) as exc:
        sys.exit(f"Rehearsal stopped: {exc}")
