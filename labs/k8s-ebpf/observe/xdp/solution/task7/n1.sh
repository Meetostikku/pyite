#!/usr/bin/env bash
# Task 7: pin xdp_stats, then reload the program in generic mode with the pinned map (map name … pinned …), so the
# counters carry over instead of starting from zero in a new map.
set -euo pipefail
[ -e /sys/fs/bpf/xdp_stats ] || bpftool map pin name xdp_stats /sys/fs/bpf/xdp_stats
ip link set dev eth1 xdpdrv off 2>/dev/null || true
ip link set dev eth1 xdpgeneric off 2>/dev/null || true
rm -f /sys/fs/bpf/xdp_drop_9999
bpftool prog load /opt/pyite/ebpf/xdp_drop_9999.o /sys/fs/bpf/xdp_drop_9999 type xdp map name xdp_stats pinned /sys/fs/bpf/xdp_stats
ip link set dev eth1 xdpgeneric pinned /sys/fs/bpf/xdp_drop_9999
