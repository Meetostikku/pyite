#!/usr/bin/env bash
# Task 3: delete w1's conntrack entry for cli-w1's flow from UDP port 40000, so its next datagram is load-balanced again.
set -euo pipefail
conntrack -D -p udp --orig-port-src 40000 --orig-dst 10.43.100.53 >/dev/null 2>&1 || true
