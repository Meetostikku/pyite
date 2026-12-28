#!/usr/bin/env bash
set -euo pipefail
docker network inspect jumbo >/dev/null 2>&1 || docker network create --subnet 10.77.0.0/24 \
  -o com.docker.network.driver.mtu=9000 jumbo >/dev/null
docker inspect big >/dev/null 2>&1 || docker run -d --name big --hostname big --network jumbo pyite/tiny >/dev/null
docker start big >/dev/null
