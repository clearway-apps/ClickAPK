#!/usr/bin/env bash
set -euo pipefail

MACOS_DIR="$(cd "$(dirname "$0")/.." && pwd -P)"
REPO_DIR="$(dirname "$MACOS_DIR")"
APP_NAME="$(plutil -extract CFBundleExecutable raw "${MACOS_DIR}/Resources/Info.plist")"
APP_ID="$(plutil -extract CFBundleIdentifier raw "${MACOS_DIR}/Resources/Info.plist")"
EXTENSIONS=(Thumbnail Preview)
TARGET_DIR="/Applications"
LEGACY_APPS=("/Applications/ClickAndroid.app" "${REPO_DIR}/dist/ClickAndroid.app" "${REPO_DIR}/dist/${APP_NAME}.app")
BUNDLE_ADB=true

ARCH="$(uname -m)"
ARCH_EXPLICIT=false
INSTALL=""
while [[ "$#" -gt 0 ]]; do
    case "$1" in
        --arch)
            [[ "$ARCH_EXPLICIT" == false && "${2:-}" =~ ^(arm64|x86_64)$ ]] || { echo "Use --arch arm64 or --arch x86_64" >&2; exit 2; }
            ARCH="$2"
            ARCH_EXPLICIT=true
            shift
            ;;
        --install)
            [[ -z "${INSTALL}" ]] || { echo "Specify one output option." >&2; exit 2; }
            INSTALL=true
            ;;
        --no-bundle-adb) BUNDLE_ADB=false ;;
        --output-dir)
            [[ -z "${INSTALL}" ]] || { echo "Specify one output option." >&2; exit 2; }
            [[ -n "${2:-}" && "$2" != --* ]] || { echo "Missing output directory." >&2; exit 2; }
            INSTALL=false
            TARGET_DIR="$2"
            shift
            ;;
        *) echo "Usage: $0 [--install | --output-dir DIR] [--arch arm64|x86_64] [--no-bundle-adb]" >&2; exit 2 ;;
    esac
    shift
done
INSTALL="${INSTALL:-true}"

if [[ "$INSTALL" == true && "$ARCH_EXPLICIT" == true ]]; then
    echo "An architecture override requires --output-dir, to avoid installing a cross-build." >&2
    exit 2
fi
if [[ "$INSTALL" == true ]]; then
    # Preserve the local install workflow. Public builds never need this identity.
    CLICKAPK_SIGNING_MODE="${CLICKAPK_SIGNING_MODE:-${CLICKANDROID_SIGNING_MODE:-self-signed}}"
fi
source "$MACOS_DIR/scripts/signing.sh"
configure_signing
"$MACOS_DIR/scripts/validate_version.sh" >/dev/null
if [[ "${SIGNING_MODE}" == app-store && "${INSTALL}" == true ]]; then
    echo "App Store signing is for staging only. Specify --output-dir DIR." >&2
    exit 2
fi
if [[ "${INSTALL}" == false ]]; then
    mkdir -p -- "${TARGET_DIR}"
    TARGET_DIR="$(cd "${TARGET_DIR}" && pwd -P)"
    if [[ "$TARGET_DIR" -ef /Applications || "$TARGET_DIR" -ef "$HOME/Applications" ||
          "$TARGET_DIR/$APP_NAME.app" -ef "/Applications/$APP_NAME.app" ]]; then
        echo "Use a staging directory outside Applications or explicitly choose --install." >&2
        exit 2
    fi
fi
TARGET_APP="${TARGET_DIR}/${APP_NAME}.app"

echo "==> Building $APP_NAME ($ARCH, release)..."
TRIPLE="$ARCH-apple-macosx13.0"
BUILD_FLAGS=(--package-path "$MACOS_DIR" -c release --triple "$TRIPLE" --scratch-path "${CLICKAPK_SCRATCH_PATH:-${CLICKANDROID_SCRATCH_PATH:-$MACOS_DIR/.build}}")
swift build "${BUILD_FLAGS[@]}" --product "$APP_NAME"
swift build "${BUILD_FLAGS[@]}" --product ClickAPKUpdater
BIN_DIR="$(swift build "${BUILD_FLAGS[@]}" --show-bin-path)"
BIN_PATH="${BIN_DIR}/${APP_NAME}"

if [[ ! -f "${BIN_PATH}" ]]; then
    echo "Error: Binary not found at ${BIN_PATH}" >&2
    exit 1
fi

echo "==> Generating application and document icons..."
# Keep the staging bundle on the same volume for an atomic install.
TMP_WORK_DIR="$(mktemp -d "${TARGET_DIR}/.${APP_NAME}.XXXXXX")"
trap 'rm -rf "${TMP_WORK_DIR}"' EXIT
ICONSET_DIR="${TMP_WORK_DIR}/AppIcon.iconset"
swift "${MACOS_DIR}/scripts/generate_icon.swift" "${ICONSET_DIR}"
iconutil -c icns "${ICONSET_DIR}" -o "${TMP_WORK_DIR}/AppIcon.icns"
DOCUMENT_FORMATS=(APK APKS XAPK)
for format in "${DOCUMENT_FORMATS[@]}"; do
    doc="${TMP_WORK_DIR}/${format}DocumentIcon"
    swift "${MACOS_DIR}/scripts/generate_icon.swift" "${doc}.iconset" --doc "${format}"
    iconutil -c icns "${doc}.iconset" -o "${doc}.icns"
done

echo "==> Building shared Quick Look parser..."
# Both extensions use the same sandbox-safe core, with no installer or ADB services.
EXT_FLAGS=(-O -parse-as-library -application-extension
    -target "$TRIPLE" -sdk "$(xcrun --show-sdk-path)")
swiftc "${EXT_FLAGS[@]}" -whole-module-optimization \
    -module-name ClickAPKCore -emit-module -emit-object \
    -emit-module-path "${TMP_WORK_DIR}/ClickAPKCore.swiftmodule" \
    "${MACOS_DIR}/Sources/ClickAPKCore/Services/AppLanguage.swift" \
    "${MACOS_DIR}/Sources/ClickAPKCore/Models/Models.swift" \
    "${MACOS_DIR}/Sources/ClickAPKCore/Services/APKParser.swift" \
    "${MACOS_DIR}/Sources/ClickAPKCore/Services/APKIconRenderer.swift" \
    -o "${TMP_WORK_DIR}/ClickAPKCore.o"

STAGING_BUNDLE="${TMP_WORK_DIR}/${APP_NAME}.app"
echo "==> Assembling ${APP_NAME}.app..."
mkdir -p "${STAGING_BUNDLE}/Contents/MacOS" "${STAGING_BUNDLE}/Contents/Resources"

cp "${BIN_PATH}" "${STAGING_BUNDLE}/Contents/MacOS/${APP_NAME}"
chmod +x "${STAGING_BUNDLE}/Contents/MacOS/${APP_NAME}"
lipo "$STAGING_BUNDLE/Contents/MacOS/$APP_NAME" -verify_arch "$ARCH"
strip -S "$STAGING_BUNDLE/Contents/MacOS/$APP_NAME"
cp "${MACOS_DIR}/Resources/Info.plist" "${STAGING_BUNDLE}/Contents/Info.plist"
UPDATER="${STAGING_BUNDLE}/Contents/Helpers/ClickAPKUpdater"
mkdir -p "${STAGING_BUNDLE}/Contents/Helpers"
cp "$BIN_DIR/ClickAPKUpdater" "$UPDATER"
lipo "$UPDATER" -verify_arch "$ARCH"
strip -S "$UPDATER"
sign_component "$UPDATER"
cp "${TMP_WORK_DIR}/AppIcon.icns" "${STAGING_BUNDLE}/Contents/Resources/AppIcon.icns"
for format in "${DOCUMENT_FORMATS[@]}"; do
    doc="${TMP_WORK_DIR}/${format}DocumentIcon"
    cp "${doc}.icns" "${STAGING_BUNDLE}/Contents/Resources/"
done

for type in "${EXTENSIONS[@]}"; do
    name="APK${type}Extension"
    bundle="${STAGING_BUNDLE}/Contents/PlugIns/${name}.appex"
    echo "==> Building ${name}..."
    mkdir -p "${bundle}/Contents/MacOS" "${bundle}/Contents/Resources"
    cp "${MACOS_DIR}/Resources/${type}Extension-Info.plist" "${bundle}/Contents/Info.plist"
    swiftc "${EXT_FLAGS[@]}" -I "${TMP_WORK_DIR}" -lcompression \
        -Xlinker -e -Xlinker _NSExtensionMain \
        "${TMP_WORK_DIR}/ClickAPKCore.o" "${MACOS_DIR}/Sources/${name}/"*.swift \
        -o "${bundle}/Contents/MacOS/${name}"
    for format in "${DOCUMENT_FORMATS[@]}"; do
        cp "${TMP_WORK_DIR}/${format}DocumentIcon.iconset/icon_512x512.png" "${bundle}/Contents/Resources/${format}.png"
    done
    lipo "$bundle/Contents/MacOS/$name" -verify_arch "$ARCH"
    permissions="${MACOS_DIR}/Resources/QuickLook.entitlements"
    if [[ "$type" == Preview ]]; then permissions="${MACOS_DIR}/Resources/Preview.entitlements"; fi
    sign_component "${bundle}" --entitlements "$permissions"
done

RESOURCES="$STAGING_BUNDLE/Contents/Resources"
mkdir -p "$RESOURCES/licenses"
cp "$REPO_DIR/LICENSE" "$REPO_DIR/THIRD_PARTY_NOTICES.md" "$RESOURCES/licenses/"
if [[ "$BUNDLE_ADB" == true ]]; then
    "$MACOS_DIR/scripts/prepare_adb.sh" "$RESOURCES" "$ARCH"
fi

echo "==> Signing $APP_NAME.app..."
sign_component "${STAGING_BUNDLE}"
/usr/bin/codesign --verify --deep --strict --all-architectures "${STAGING_BUNDLE}"

is_our_app() {
    local identifier
    [[ -d "$1" && ! -L "$1" ]] || return 1
    identifier="$(plutil -extract CFBundleIdentifier raw "$1/Contents/Info.plist")" || return 1
    [[ "${identifier}" == "${APP_ID}" || "${identifier}" == com.clickandroid.installer ]]
}

if [[ -L "${TARGET_APP}" ]] || { [[ -e "${TARGET_APP}" ]] && ! is_our_app "${TARGET_APP}"; }; then
    echo "Error: Refusing to replace an unrelated app at ${TARGET_APP}" >&2
    exit 1
fi
echo "==> Writing ${TARGET_APP}..."
# On upgrade, swap in the signed bundle. The EXIT trap removes the old copy.
swift -e '
import Darwin
let source = CommandLine.arguments[1], target = CommandLine.arguments[2]
if renamex_np(source, target, UInt32(RENAME_EXCL)) != 0 {
    guard errno == EEXIST, renamex_np(source, target, UInt32(RENAME_SWAP)) == 0 else {
        perror("Could not install \(target)")
        exit(1)
    }
}
' "${STAGING_BUNDLE}" "${TARGET_APP}"

if [[ "${INSTALL}" == false ]]; then
    echo "Done! Built ${TARGET_APP}"
    exit 0
fi

LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
for legacy_app in "${LEGACY_APPS[@]}"; do
    [[ "${legacy_app}" -ef "${TARGET_APP}" ]] && continue
    is_our_app "${legacy_app}" || continue
    echo "==> Moving ${legacy_app} to Trash..."
    if trashed_app="$(swift -e '
import Foundation
let url = URL(fileURLWithPath: CommandLine.arguments[1])
var destination: NSURL?
do {
    try FileManager.default.trashItem(at: url, resultingItemURL: &destination)
    if let path = destination?.path { print(path) }
} catch {
    print(error.localizedDescription)
    exit(1)
}
' "${legacy_app}")"; then
        # Launch Services can follow the bundle into the Trash.
        if [[ -x "${LSREGISTER}" && -n "${trashed_app}" ]]; then
            "${LSREGISTER}" -u "${trashed_app}" || true
        fi
    else
        echo "Warning: Could not move ${legacy_app} to Trash: ${trashed_app}" >&2
    fi
done
if [[ -x "${LSREGISTER}" ]]; then
    "${LSREGISTER}" -f "${TARGET_APP}" || true
fi
echo "==> Registering Quick Look extensions..."
for type in "${EXTENSIONS[@]}"; do
    name="APK${type}Extension"
    bundle="${TARGET_APP}/Contents/PlugIns/${name}.appex"
    identifier=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "${bundle}/Contents/Info.plist")
    killall "${name}" 2>/dev/null || true
    pluginkit -a "${bundle}"
    pluginkit -e use -i "${identifier}"
done
qlmanage -r >/dev/null 2>&1 || true
qlmanage -r cache >/dev/null 2>&1 || true
echo "Done! Installed to ${TARGET_APP}"
