#!/usr/bin/env bash
# Build a Windows installer from an immutable portable staging directory.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
stage="$(cd "${1:?Supply the portable stage directory}" && pwd)"
output="${2:?Supply the output EXE path}"
version="${3:-1.3.0}"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Expected a three-part version, e.g. 1.3.0" >&2; exit 1; }
for f in ClickAPK.exe ClickAPK.Updater.exe ClickAPK.files ClickAPK.Inspect.exe ClickAPK.ico; do
  [[ -s "$stage/$f" ]] || { echo "Missing $stage/$f" >&2; exit 1; }
done
for f in ClickAPK.Shell.dll ClickAPK.installed; do
  [[ ! -e "$stage/$f" ]] || { echo "Installer-only file in portable stage: $f" >&2; exit 1; }
done
mkdir -p "$(dirname "$output")"
output="$(cd "$(dirname "$output")" && pwd)/$(basename "$output")"
[[ "$output" != "$stage/"* ]] || { echo 'Output must be outside the stage directory.' >&2; exit 1; }
nsis="${MAKENSIS:-makensis}"
if ! command -v "$nsis" >/dev/null; then
  echo 'Set MAKENSIS to the NSIS makensis executable.' >&2
  exit 1
fi
if [[ -z "${NSISDIR:-}" ]]; then
  prefix="$(cd "$(dirname "$(command -v "$nsis")")/.." && pwd)"
  if [[ -d "$prefix/share/nsis/Stubs" ]]; then export NSISDIR="$prefix/share/nsis"; fi
fi
scratch="$(mktemp -d "${TMPDIR:-/tmp}/ClickAPK-setup.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
bash "$here/../src/Shell/build-cross.sh" "$scratch"
"$nsis" -V3 -INPUTCHARSET UTF8 "-DSTAGE=$stage" "-DOUTPUT=$output" "-DVER=$version" \
  "-DSHELL_DLL=$scratch/ClickAPK.Shell.dll" "$here/ClickAPK.nsi"
test -s "$output"
