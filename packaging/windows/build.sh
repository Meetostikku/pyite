#!/usr/bin/env bash
# Build PYITE-Setup-<version>.exe with NSIS 3 (makensis, zlib license: brew install makensis / apt install nsis).
#   packaging/windows/build.sh [OUT_DIR]      version from VERSION; default OUT_DIR dist/
# Stages up.ps1, pyite.ps1, pyite.cmd, VERSION and the license, then runs makensis. Prints the .exe's sha256 for the
# winget manifest (packaging/winget). Unsigned; signing is a separate, later step.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="$(mkdir -p "${1:-$ROOT/dist}" && cd "${1:-$ROOT/dist}" && pwd)"
V="$(tr -d ' \n' < "$ROOT/VERSION")"
command -v makensis >/dev/null || { echo "makensis (NSIS 3) is needed: brew install makensis, or apt install nsis"; exit 1; }
# makensis aborts (std::bad_alloc) under the C locale (#2927): run it under UTF-8
st="$(mktemp -d)"; trap 'rm -rf "$st"' EXIT
cp "$ROOT/vm/up.ps1" "$ROOT/packaging/windows/pyite.ps1" "$ROOT/packaging/windows/pyite.cmd" "$ROOT/VERSION" "$st/"
sed 's/$/\r/' "$ROOT/LICENSE" > "$st/LICENSE.txt"
LC_ALL=en_US.UTF-8 makensis -V2 -DVERSION="$V" -DSTAGE="$st" -DOUTDIR="$OUT" "$ROOT/packaging/windows/pyite.nsi"
if command -v sha256sum >/dev/null; then sum="$(sha256sum "$OUT/PYITE-Setup-$V.exe" | cut -d' ' -f1)"; else sum="$(shasum -a 256 "$OUT/PYITE-Setup-$V.exe" | cut -d' ' -f1)"; fi
echo "$sum  PYITE-Setup-$V.exe" > "$OUT/PYITE-Setup-$V.exe.sha256"
echo "$OUT/PYITE-Setup-$V.exe  sha256 $sum"
