#!/usr/bin/env bash
# Ticket 3: the guard tool's uninstall removed only its command. Its XDP program stayed attached to eth1 in
# generic mode, still dropping TCP 8081, and its program and maps stayed pinned in /sys/fs/bpf/guard.
set -euo pipefail
ip link set dev eth1 xdpgeneric off 2>/dev/null || true
rm -rf /sys/fs/bpf/guard
