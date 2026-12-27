#!/usr/bin/env bash
# Task 3: a web server on client, port 8081, that logs each caller's address to /var/log/whoami.log.
set -euo pipefail
if ! pgrep -f 'http.server 8081' >/dev/null; then
  cd /srv && setsid nohup python3 -m http.server 8081 >/dev/null 2>>/var/log/whoami.log </dev/null &
fi
