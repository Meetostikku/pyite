#!/usr/bin/env bash
set -euo pipefail
docker inspect hostweb >/dev/null 2>&1 || docker run -d --name hostweb --network host pyite/tiny \
  sh -c 'hostname > /www/index.html; exec httpd -f -p 8081 -h /www' >/dev/null
docker start hostweb >/dev/null
