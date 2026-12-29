#!/usr/bin/env bash
# Usage: CXX=/path/to/x86_64-w64-mingw32-clang++ bash build-cross.sh <out-dir>
set -euo pipefail
src="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
out="${1:?Specify an output directory}"
mkdir -p "$out"
cxx="${CXX:-x86_64-w64-mingw32-clang++}"
if ! command -v "$cxx" >/dev/null; then
  echo 'Set CXX to the x86_64-w64-mingw32-clang++ executable.' >&2
  exit 1
fi
"$cxx" -std=c++17 -O2 -Wall -Wextra -Werror -shared -static -s \
  "$src/Shell.cpp" "$src/Preview.cpp" "$src/Inspector.cpp" "$src/InfoTip.cpp" "$src/Shell.def" \
  -Wl,--dynamicbase,--nxcompat,--high-entropy-va \
  -lole32 -luuid -lwindowscodecs -lcrypt32 -lcomctl32 -lshell32 -lgdi32 -luser32 -ladvapi32 \
  -o "$out/ClickAPK.Shell.dll"
