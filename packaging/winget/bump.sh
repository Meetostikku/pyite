#!/usr/bin/env bash
# Point the winget manifests at a release's installer: bump.sh dist/PYITE-Setup-0.3.2.exe
set -euo pipefail
exe="${1:?usage: bump.sh PYITE-Setup-<version>.exe}"
v="$(basename "$exe")"; v="${v#PYITE-Setup-}"; v="${v%.exe}"
[[ "$v" =~ ^[0-9][0-9A-Za-z.+-]*$ ]] || { echo "can't read a version from $exe"; exit 2; }
if command -v sha256sum >/dev/null; then sum="$(sha256sum "$exe" | cut -d' ' -f1)"; else sum="$(shasum -a 256 "$exe" | cut -d' ' -f1)"; fi
d="$(cd "$(dirname "$0")" && pwd)"
for f in "$d"/Meetostikku.PYITE*.yaml; do
  sed -i.bak -E "s#^PackageVersion: .*#PackageVersion: ${v}#; s#(InstallerUrl: .*/download/)v[^/]+/PYITE-Setup-[^/]+\.exe#\1v${v}/PYITE-Setup-${v}.exe#; s#InstallerSha256: .*#InstallerSha256: ${sum}#" "$f"
  rm -f "$f.bak"
done
echo "winget manifests: ${v}, sha256 ${sum}"
