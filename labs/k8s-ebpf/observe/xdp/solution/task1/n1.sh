#!/usr/bin/env bash
# Task 1: try to load xdp_bad.o, which the verifier refuses (no NULL check after its map lookup), and keep
# bpftool's log with the verifier's output. The load fails, so nothing is pinned or attached.
set -uo pipefail
rm -f /sys/fs/bpf/xdp_bad
bpftool -d prog load /opt/pyite/ebpf/xdp_bad.o /sys/fs/bpf/xdp_bad type xdp >/root/ebpf/verifier-bad.txt 2>&1 || true
