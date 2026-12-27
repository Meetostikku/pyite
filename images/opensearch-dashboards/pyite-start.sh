#!/bin/sh
# pyite/opensearch-dashboards' start command: as pyite/opensearch's, for OpenSearch Dashboards (user 1000).
cd /usr/share/opensearch-dashboards || exit 1
exec chroot --userspec=1000:1000 --skip-chdir / ./opensearch-dashboards-docker-entrypoint.sh "$@"   # coreutils: user 1000, the same root
