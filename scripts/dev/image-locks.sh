#!/bin/sh
# Write images/<name>/lock.txt from the pyite/<name>:latest images in this machine's Docker (run it in the PYITE
# VM). Only after a release's full test run passed on exactly these images: the lock says "this is known good".
# Usage: scripts/dev/image-locks.sh "<release and date>" [image ...]   (default: all seven PYITE images)
set -eu
cd "$(dirname "$0")/../.."
note=${1:?say which test run these images passed, e.g. "the 0.3.0 full test run (Jan 20, 2027)"}; shift
[ $# -gt 0 ] || set -- frr host docker kube voip linux linux-el
for i in "$@"; do
  # shellcheck disable=SC2016  # the ${...} and %{...} are dpkg's and rpm's own formats
  list=$(docker run --rm --entrypoint sh "pyite/$i:latest" -c '
    if command -v apk >/dev/null 2>&1; then apk info -v 2>/dev/null
    elif command -v dpkg-query >/dev/null 2>&1; then dpkg-query -W -f "\${Package}=\${Version}\n"
    else rpm -qa --qf "%{NAME}-%{VERSION}-%{RELEASE}\n"; fi' | sort)
  arch=$(docker run --rm --entrypoint uname "pyite/$i:latest" -m)
  { echo "# pyite/$i: the packages in the image that passed $note."
    echo "# Checked at the end of every build by images/pins/pyite-lockcheck. Regenerate: scripts/dev/image-locks.sh"
    echo "# arch: $arch"
    echo "$list"; } > "images/$i/lock.txt"
  echo "images/$i/lock.txt: $(echo "$list" | wc -l) packages ($arch)"
done
