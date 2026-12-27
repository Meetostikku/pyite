#!/usr/bin/env bash
set -euo pipefail
docker inspect web1 >/dev/null 2>&1 || docker run -d --name web1 --hostname web1 pyite/tiny >/dev/null
docker start web1 >/dev/null
