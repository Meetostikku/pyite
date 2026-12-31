#!/usr/bin/env bash
# Point the Homebrew formula at a release tarball: bump.sh dist/pyite-0.3.2.tar.gz
# Sets url (the GitHub release download for that version) and sha256 in packaging/homebrew/pyite.rb.
set -euo pipefail
tgz="${1:?usage: bump.sh pyite-<version>.tar.gz}"
v="$(basename "$tgz")"; v="${v#pyite-}"; v="${v%.tar.gz}"
[[ "$v" =~ ^[0-9][0-9A-Za-z.+-]*$ ]] || { echo "can't read a version from $tgz"; exit 2; }
if command -v sha256sum >/dev/null; then sum="$(sha256sum "$tgz" | cut -d' ' -f1)"; else sum="$(shasum -a 256 "$tgz" | cut -d' ' -f1)"; fi
rb="$(cd "$(dirname "$0")" && pwd)/pyite.rb"
sed -i.bak -E "s#^  url \".*\"#  url \"https://github.com/Meetostikku/pyite/releases/download/v${v}/pyite-${v}.tar.gz\"#; s#^  sha256 \".*\"#  sha256 \"${sum}\"#" "$rb"
rm -f "$rb.bak"
echo "pyite.rb: ${v}, sha256 ${sum}"
