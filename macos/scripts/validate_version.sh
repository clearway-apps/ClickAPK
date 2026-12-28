#!/usr/bin/env bash
# Print the version only after every bundle passes the same release contract.
set -euo pipefail
macos_dir="$(cd "$(dirname "$0")/.." && pwd -P)"
resources="$macos_dir/Resources"
read_key() { plutil -extract "$2" raw "$1"; }
version="$(read_key "$resources/Info.plist" CFBundleShortVersionString)"
build="$(read_key "$resources/Info.plist" CFBundleVersion)"
if [[ ! "$version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ || ! "$build" =~ ^[1-9][0-9]*$ ]]; then
    echo "Expected an X.Y.Z version and a positive build number." >&2
    exit 1
fi
for plist in Info.plist PreviewExtension-Info.plist ThumbnailExtension-Info.plist; do
    file="$resources/$plist"
    if [[ "$(read_key "$file" CFBundleShortVersionString)" != "$version" ||
          "$(read_key "$file" CFBundleVersion)" != "$build" ||
          "$(read_key "$file" LSMinimumSystemVersion)" != 13.0 ]]; then
        echo "Version, build or minimum macOS mismatch: $plist" >&2
        exit 1
    fi
done
if [[ $# -gt 0 && "$1" != "v$version" ]]; then
    echo "Expected tag v$version, got $1" >&2
    exit 1
fi
echo "$version"
