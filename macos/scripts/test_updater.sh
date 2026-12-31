#!/usr/bin/env bash
# Exercise the helper without touching Applications, Finder registrations or devices.
set -euo pipefail
macos_dir="$(cd "$(dirname "$0")/.." && pwd -P)"
work="$(mktemp -d "${TMPDIR:-/tmp}/clickapk-updater.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
swiftc -parse-as-library "$macos_dir"/Sources/ClickAPKUpdater/*.swift -o "$work/ClickAPKUpdater"
swiftc -parse-as-library "$macos_dir/Sources/ClickAPKUpdater/UpdateTransaction.swift" \
    "$macos_dir/Tests/ClickAPKUpdaterTests/Verify.swift" -o "$work/Verify"
"$work/Verify"
