#!/usr/bin/env bash
# Materialize only the pinned adb and its notices, never an arbitrary executable from PATH.
set -euo pipefail
MACOS_DIR="$(cd "$(dirname "$0")/.." && pwd -P)"
source "$MACOS_DIR/scripts/adb.lock"
if [[ $# != 2 || ! -d "$1" || ! "$2" =~ ^(arm64|x86_64)$ ]]; then
    echo "Usage: $0 APP_RESOURCES_DIR {arm64|x86_64}" >&2
    exit 2
fi
resources="$1"
arch="$2"
archive="platform-tools_r$ADB_VERSION-darwin.zip"
url="https://dl.google.com/android/repository/$archive"
cache="${CLICKAPK_CACHE_DIR:-${CLICKANDROID_CACHE_DIR:-$MACOS_DIR/.deps}}"
custom_archive="${CLICKAPK_ADB_ARCHIVE:-${CLICKANDROID_ADB_ARCHIVE:-}}"
file="${custom_archive:-$cache/$archive}"
sha256() { /usr/bin/shasum -a 256 < "$1" | awk '{print $1}'; }
check() {
    if [[ "$(sha256 "$1")" != "$2" ]]; then
        echo "SHA-256 mismatch: $1. Discard the file and check macos/scripts/adb.lock." >&2
        exit 1
    fi
}
if [[ ! -f "$file" ]]; then
    if [[ -n "$custom_archive" ]]; then
        echo "Cannot read local Platform-Tools archive: $file" >&2
        exit 1
    fi
    mkdir -p "$cache"
    temp="$(mktemp "$cache/.$archive.XXXXXX")"
    trap 'rm -f "$temp"' EXIT
    echo "==> Fetching $archive"
    /usr/bin/curl --proto '=https' --proto-redir '=https' --fail --show-error --silent --location \
        --retry 2 --connect-timeout 15 --max-time 180 --output "$temp" "$url"
    check "$temp" "$ADB_ARCHIVE_SHA256"
    mv -f "$temp" "$file"
fi
check "$file" "$ADB_ARCHIVE_SHA256"
mkdir -p "$resources/licenses"
/usr/bin/unzip -p "$file" platform-tools/adb > "$resources/adb"
/usr/bin/unzip -p "$file" platform-tools/NOTICE.txt > "$resources/licenses/ADB-NOTICE.txt"
/usr/bin/unzip -p "$file" platform-tools/source.properties > "$resources/licenses/ADB-source.properties"
check "$resources/adb" "$ADB_BINARY_SHA256"
check "$resources/licenses/ADB-NOTICE.txt" "$ADB_NOTICE_SHA256"
grep -Fxq "Pkg.Revision=$ADB_VERSION" "$resources/licenses/ADB-source.properties"
chmod 755 "$resources/adb"
# Keep Google's signed universal binary intact. Do not thin or re-sign it.
lipo "$resources/adb" -verify_arch "$arch"
codesign --verify --strict --all-architectures "$resources/adb"
echo "==> Verified adb $ADB_VERSION for $arch"
