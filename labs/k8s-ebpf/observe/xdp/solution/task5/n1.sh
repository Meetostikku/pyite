#!/usr/bin/env bash
# Task 3: the same object in generic mode, which runs after the kernel has built the sk_buff: detach, drop the
# pin, load it again and attach it with xdpgeneric.
set -euo pipefail
ip link set dev eth1 xdpdrv off 2>/dev/null || true
ip link set dev eth1 xdpgeneric off 2>/dev/null || true
rm -f /sys/fs/bpf/xdp_drop_9999
bpftool prog load /opt/pyite/ebpf/xdp_drop_9999.o /sys/fs/bpf/xdp_drop_9999 type xdp
ip link set dev eth1 xdpgeneric pinned /sys/fs/bpf/xdp_drop_9999
