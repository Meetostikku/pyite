#!/usr/bin/env bash
set -euo pipefail
docker network inspect direct >/dev/null 2>&1 || docker network create --subnet 10.99.0.0/24 \
  -o com.docker.network.bridge.enable_ip_masquerade=false direct >/dev/null
docker inspect probe >/dev/null 2>&1 || docker run -d --name probe --hostname probe --network direct --ip 10.99.0.2 pyite/tiny >/dev/null
docker start probe >/dev/null
