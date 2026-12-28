#!/usr/bin/env bash
# Assemble a candidate without touching the installed app or registering extensions.
set -euo pipefail
macos_dir="$(cd "$(dirname "$0")/.." && pwd -P)"
repo_dir="$(dirname "$macos_dir")"
arch="$(uname -m)"
output="$repo_dir/dist/release"
usage() { echo "Usage: $0 [--arch arm64|x86_64] [--output-dir DIR]" >&2; exit 2; }
while (( $# )); do
    [[ $# -ge 2 && -n "$2" && "$2" != --* ]] || usage
    case "$1" in
        --arch) arch="$2" ;;
        --output-dir) output="$2" ;;
        *) usage ;;
    esac
    shift 2
done
[[ "$arch" == arm64 || "$arch" == x86_64 ]] || usage
version="$("$macos_dir/scripts/validate_version.sh")"
name="ClickAPK-$version-macos-$arch.dmg"
mkdir -p -- "$output"
output="$(cd "$output" && pwd -P)"
[[ ! -d "$output/$name" && ! -L "$output/$name" ]] || { echo "Unsafe output path: $name" >&2; exit 1; }
work="$(mktemp -d "$output/.pack-$arch.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
stage="$work/image"
"$macos_dir/scripts/build_app.sh" --output-dir "$stage" --arch "$arch"
ln -s /Applications "$stage/Applications"
# The mounted volume contains only the app and an Applications shortcut.
hdiutil create -quiet -fs HFS+ -volname "ClickAPK $version" -format UDZO \
    -nospotlight -srcfolder "$stage" "$work/$name"
"$macos_dir/scripts/verify_release.sh" "$work/$name" "$arch" "$version"
mv -f "$work/$name" "$output/$name"
echo "==> $output/$name"
(cd "$output" && shasum -a 256 "$name")
