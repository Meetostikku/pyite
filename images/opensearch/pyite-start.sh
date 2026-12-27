#!/bin/sh
# pyite/opensearch's start command. The container runs as root, so labctl's start steps (ip addr, the default
# route) work as on every PYITE node; OpenSearch itself refuses to run as root, so its own entrypoint runs as the
# image's user opensearch, with the environment the lab gives the node.
cd /usr/share/opensearch || exit 1
exec chroot --userspec=1000:1000 --skip-chdir / ./opensearch-docker-entrypoint.sh "$@"   # coreutils: user 1000, the same root
