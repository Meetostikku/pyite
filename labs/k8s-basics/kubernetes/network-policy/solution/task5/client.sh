#!/usr/bin/env bash
# Task 5: a web server on client, port 8080 (a machine on the users' LAN that books must not reach).
set -euo pipefail
mkdir -p /srv/client && echo client > /srv/client/index.html
pgrep -f 'http.server 8080 --bind 192.168.20.100' >/dev/null || \
  (cd /srv/client && setsid nohup python3 -m http.server 8080 --bind 192.168.20.100 >/var/log/client-web.log 2>&1 </dev/null &)
for _ in $(seq 1 25); do curl -s -m1 http://192.168.20.100:8080/ >/dev/null && break; sleep 0.2; done
