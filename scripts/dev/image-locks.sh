#!/bin/sh
# Write images/<name>/lock.txt from the pyite/<name>:latest images in this machine's Docker (run it in the PYITE
# VM). Only after a release's full test run passed on exactly these images: the lock says "this is known good".
# Usage: scripts/dev/image-locks.sh "<release and date>" [image ...]   (default: every PYITE image)
# PYITE_LOCK_TAG=dev reads pyite/<name>:dev instead (a new image's first lock, before it is ever tagged latest).
# The list comes from images/pins/pyite-lockcheck --print, the same code that checks it at build time: the
# distribution's packages, then a "# pip", "# galaxy" or "# tofu" section when the image has a venv in
# /opt/pyite/venv, Ansible collections, or an OpenTofu mirror in /opt/pyite/tofu-mirror.
set -eu
cd "$(dirname "$0")/../.."
note=${1:?say which test run these images passed, e.g. "the 0.3.0 full test run (Jan 20, 2027)"}; shift
tag=${PYITE_LOCK_TAG:-latest}
[ $# -gt 0 ] || set -- frr frr-snmp host otel docker kube kube-images voip linux auto ident webapp sse linux-el netbox netbox-db vmguest
for i in "$@"; do
  list=$(docker run --rm --entrypoint sh -v "$PWD/images/pins/pyite-lockcheck:/tmp/pyite-lockcheck:ro" \
    "pyite/$i:$tag" /tmp/pyite-lockcheck --print)
  arch=$(docker run --rm --entrypoint uname "pyite/$i:$tag" -m)
  { echo "# pyite/$i: the packages in the image that passed $note."
    echo "# Checked at the end of every build by images/pins/pyite-lockcheck. Regenerate: scripts/dev/image-locks.sh"
    echo "# arch: $arch"
    echo "$list"; } > "images/$i/lock.txt"
  echo "images/$i/lock.txt: $(echo "$list" | grep -vc '^#') lines ($arch)"
done
