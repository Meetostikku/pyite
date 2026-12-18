#!/usr/bin/env bash
set -euo pipefail
docker inspect shop >/dev/null 2>&1 || docker run -d --name shop --hostname shop --network appnet -p 8080:80 pyite/tiny >/dev/null
docker start shop >/dev/null
