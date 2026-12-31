#!/usr/bin/env bash
# Verify the actual read-only disk image. Never launch the mounted app or register it.
set -euo pipefail
macos_dir="$(cd "$(dirname "$0")/.." && pwd -P)"
repo_dir="$(dirname "$macos_dir")"
source "$macos_dir/scripts/adb.lock"
fail() { echo "Release validation failed: $*" >&2; exit 1; }
[[ $# == 3 ]] || fail "usage: $0 DMG {arm64|x86_64} X.Y.Z"
image="$1"
arch="$2"
version="$3"
[[ -f "$image" && ! -L "$image" && "$image" != -* ]] || fail "not a local image: $image"
[[ "$arch" == arm64 || "$arch" == x86_64 ]] || fail "unexpected architecture: $arch"
[[ "${image##*/}" == "ClickAPK-$version-macos-$arch.dmg" ]] || fail "unexpected filename"
"$macos_dir/scripts/validate_version.sh" "v$version" >/dev/null
build="$(plutil -extract CFBundleVersion raw "$macos_dir/Resources/Info.plist")"
hdiutil verify -quiet "$image"
mount_dir="$(mktemp -d "${TMPDIR:-/tmp}/clickapk-verify.XXXXXXXX")"
mounted=false
cleanup() {
    if [[ "$mounted" == true ]]; then
        hdiutil detach -quiet "$mount_dir" || { echo "Could not detach $mount_dir" >&2; exit 1; }
    fi
    rmdir "$mount_dir" 2>/dev/null || true
}
trap cleanup EXIT
hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$mount_dir" "$image"
mounted=true
app="$mount_dir/ClickAPK.app"
[[ "$(readlink "$mount_dir/Applications")" == /Applications ]] || fail "Applications shortcut"
apps=("$mount_dir"/*.app)
[[ ${#apps[@]} == 1 && "${apps[0]}" == "$app" ]] || fail "unexpected apps"
extensions=("$app/Contents/PlugIns"/*.appex)
[[ ${#extensions[@]} == 2 ]] || fail "expected two Quick Look extensions"
check_bundle() {
    local bundle="$1" id="$2" exe="$3" display="$4" info="$1/Contents/Info.plist" bin="$1/Contents/MacOS/$3"
    [[ -d "$bundle" && ! -L "$bundle" && -x "$bin" && ! -L "$bin" ]] || fail "missing $exe"
    [[ "$(plutil -extract CFBundleIdentifier raw "$info")" == "$id" &&
       "$(plutil -extract CFBundleDisplayName raw "$info")" == "$display" &&
       "$(plutil -extract CFBundleName raw "$info")" == "$exe" &&
       "$(plutil -extract CFBundleExecutable raw "$info")" == "$exe" &&
       "$(plutil -extract CFBundleShortVersionString raw "$info")" == "$version" &&
       "$(plutil -extract CFBundleVersion raw "$info")" == "$build" &&
       "$(plutil -extract LSMinimumSystemVersion raw "$info")" == 13.0 ]] || fail "$exe metadata"
    [[ "$(lipo -archs "$bin")" == "$arch" ]] || fail "$exe architecture"
    codesign --verify --strict --all-architectures "$bundle"
    if [[ "$bundle" == *.appex ]]; then
        local expected="$macos_dir/Resources/QuickLook.entitlements"
        if [[ "$exe" == APKPreviewExtension ]]; then expected="$macos_dir/Resources/Preview.entitlements"; fi
        codesign -d --entitlements - --xml "$bundle" 2>/dev/null |
            python3 -c 'import plistlib, sys
with open(sys.argv[1], "rb") as f:
    sys.exit(0 if plistlib.loads(sys.stdin.buffer.read()) == plistlib.load(f) else 1)' "$expected" ||
            fail "$exe entitlements"
    fi
}
check_bundle "$app" com.clickapk.installer ClickAPK ClickAPK
updater="$app/Contents/Helpers/ClickAPKUpdater"
[[ -x "$updater" && ! -L "$updater" && "$(lipo -archs "$updater")" == "$arch" ]] || fail "updater"
codesign --verify --strict --all-architectures "$updater"
check_bundle "$app/Contents/PlugIns/APKPreviewExtension.appex" com.clickapk.installer.preview APKPreviewExtension "ClickAPK Preview"
check_bundle "$app/Contents/PlugIns/APKThumbnailExtension.appex" com.clickapk.installer.thumbnail APKThumbnailExtension "ClickAPK Thumbnailer"
resources="$app/Contents/Resources"
for icon in AppIcon APKDocumentIcon APKSDocumentIcon XAPKDocumentIcon; do
    [[ -s "$resources/$icon.icns" ]] || fail "$icon"
done
for license in LICENSE THIRD_PARTY_NOTICES.md; do
    cmp "$repo_dir/$license" "$resources/licenses/$license" || fail "$license"
done
check_digest() {
    [[ -s "$1" && ! -L "$1" && "$(shasum -a 256 < "$1" | awk '{print $1}')" == "$2" ]] || fail "digest of $1"
}
check_digest "$resources/licenses/ADB-NOTICE.txt" "$ADB_NOTICE_SHA256"
grep -Fxq "Pkg.Revision=$ADB_VERSION" "$resources/licenses/ADB-source.properties" || fail "adb version"
check_digest "$resources/adb" "$ADB_BINARY_SHA256"
[[ -x "$resources/adb" ]] || fail "adb executable bit"
lipo "$resources/adb" -verify_arch "$arch"
codesign --verify --strict --all-architectures "$resources/adb"
codesign --verify --deep --strict --all-architectures "$app"
if [[ "$arch" == "$(uname -m)" ]]; then
    # This subcommand does not start an adb server or talk to a connected device.
    "$resources/adb" version | grep -F "Version $ADB_VERSION-" >/dev/null || fail "bundled adb cannot run"
fi
echo "==> Verified $version ($build), $arch, both Quick Look extensions, adb and notices."
