#!/usr/bin/env bash
set -euo pipefail
docker network inspect appnet >/dev/null 2>&1 || docker network create --subnet 10.88.0.0/24 appnet >/dev/null
for c in web app; do
  docker inspect "$c" >/dev/null 2>&1 || docker run -d --name "$c" --hostname "$c" --network appnet pyite/tiny >/dev/null
  docker start "$c" >/dev/null
done
